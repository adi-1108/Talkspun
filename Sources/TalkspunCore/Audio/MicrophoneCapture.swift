// Records dictation: picks the microphone, keeps going when it is unplugged, and returns every sample until the stop.
// Adapted from FluidVoice (GPLv3), the capture path of ASRService.swift and AudioCaptureIdlePolicy.swift.
import Accelerate
import Foundation
import TalkspunModel

public final class MicrophoneCapture: AudioCapturing, @unchecked Sendable {
    /// Times that tests shorten.
    struct Timing: Sendable {
        /// A device that opened but delivers nothing for this long has failed.
        var firstAudio = 2.0
        /// Pause before another try, while macOS sorts out its devices.
        var settle = 0.3
        /// A Bluetooth headset that just connected may refuse for a few seconds.
        var bluetooth = 5.0
        /// A driver that hangs must not hang the app.
        var startLimit = 12.0
        var stopLimit = 1.5
    }

    private let hardware: any InputHardware
    private let timing: Timing
    private let lock = NSLock()
    private var recording: Recording?

    public convenience init() {
        self.init(hardware: CoreAudioHardware())
        // The first question to Core Audio takes about 70 ms, later ones less than one. Better now than at the first key press.
        DispatchQueue.global(qos: .utility).async { _ = CoreAudio.devices() }
    }

    init(hardware: any InputHardware, timing: Timing = Timing()) {
        self.hardware = hardware
        self.timing = timing
    }

    public func microphones() -> [Microphone] {
        self.hardware.devices().filter { $0.hasInput && !$0.isAggregate }
            .map { Microphone(id: $0.uid, name: $0.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Returns when the first audio is in, so the app can say "speak now" and mean it.
    public func start(microphoneID: String?, level: @escaping @Sendable (Float) -> Void,
                      failure: @escaping @Sendable (String) -> Void) async throws -> SampleBuffer {
        let recording = Recording(wanted: microphoneID, hardware: self.hardware, timing: self.timing, level: level, failure: failure)
        self.swap(recording)?.end { _ in }
        return try await withCheckedThrowingContinuation { continuation in
            recording.begin { continuation.resume(with: $0) }
        }
    }

    public func stop() async -> [Float] {
        guard let recording = self.swap(nil) else { return [] }
        return await withCheckedContinuation { continuation in
            recording.end { continuation.resume(returning: $0) }
        }
    }

    private func swap(_ next: Recording?) -> Recording? {
        self.lock.withLock {
            defer { self.recording = next }
            return self.recording
        }
    }
}

/// One recording, over one or more devices.
private final class Recording: @unchecked Sendable {
    /// An opened device. The highest number that delivered audio is the one in use.
    private struct Source {
        var number: Int
        var device: InputDevice
        var input: any OpenInput
    }

    private let buffer = SampleBuffer()
    private let wanted: String?
    private let hardware: any InputHardware
    private let timing: MicrophoneCapture.Timing
    private let level: @Sendable (Float) -> Void
    private let failure: @Sendable (String) -> Void

    /// Opens and closes devices, one step at a time. Core Audio may block here for as long as it likes.
    private let control = DispatchQueue(label: "talkspun.microphone.control", qos: .userInteractive)
    // Used on `control` only.
    private var source: Source?
    private var opened = 0
    /// Devices that did not work in this recording. They get no second chance until the next one.
    private var failed = Set<String>()
    private var watch: DispatchSourceTimer?

    private let lock = NSLock()
    // Guarded by `lock`.
    private var active = 0
    private var brokenSource = 0
    private var isEnded = false
    /// Answers the caller that waits for the first audio.
    private var opening: FirstAnswer<Result<SampleBuffer, any Error>>?
    private var resampler: Resampler?
    private var meter: [Float] = []
    private var lastArrival = DispatchTime.now()
    private var recordedUntil: UInt64 = 0
    private var silentSeconds = 0.0
    private var hasHeardSound = false
    private let news = DispatchSemaphore(value: 0)

    init(wanted: String?, hardware: any InputHardware, timing: MicrophoneCapture.Timing,
         level: @escaping @Sendable (Float) -> Void, failure: @escaping @Sendable (String) -> Void) {
        self.wanted = wanted
        self.hardware = hardware
        self.timing = timing
        self.level = level
        self.failure = failure
    }

    func begin(_ reply: @escaping @Sendable (Result<SampleBuffer, any Error>) -> Void) {
        let answer = FirstAnswer(reply)
        self.lock.withLock { self.opening = answer }
        self.control.async {
            do {
                try self.openMicrophone()
                self.startWatching()
                answer.give(.success(self.buffer))
            } catch {
                self.source?.input.close()
                self.source = nil
                answer.give(.failure(error))
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + self.timing.startLimit) {
            // Nobody waits any more, so it must not start to record later.
            if answer.give(.failure(CaptureError.silent("The microphone"))) { self.end { _ in } }
        }
    }

    func end(_ reply: @escaping @Sendable ([Float]) -> Void) {
        let answer = FirstAnswer(reply)
        let stopTime = mach_absolute_time()
        let opening = self.lock.withLock {
            self.isEnded = true
            return self.opening
        }
        self.news.signal() // Ends a start that still waits for audio.
        // A driver that hangs keeps only this recording waiting, not the next one.
        opening?.give(.failure(CancellationError()))
        self.control.async {
            self.watch?.cancel()
            self.waitForAudio(until: stopTime)
            self.source?.input.close()
            self.source = nil
            self.lock.withLock { self.flushResampler() }
            answer.give(self.buffer.all())
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + self.timing.stopLimit) { answer.give(self.buffer.all()) }
    }

    /// The last word is still on its way through the hardware when the key goes up. The block that holds it arrives
    /// within about 10 ms, a little later over Bluetooth.
    private func waitForAudio(until stopTime: UInt64) {
        let limit = DispatchTime.now() + 0.1
        while DispatchTime.now() < limit, self.source != nil,
              self.lock.withLock({ self.recordedUntil < stopTime && self.brokenSource < self.active }) { usleep(1000) }
    }

    // MARK: - Choosing a device

    /// The chosen microphone, then the system's, then any real one.
    private func candidates() -> [InputDevice] {
        let devices = self.hardware.devices()
        let standard = self.hardware.defaultInput()
        // A headset that just connected can be listed before its microphone is: worth waiting for when it was chosen.
        let chosen = devices.filter { $0.uid == self.wanted && ($0.hasInput || $0.isBluetooth) }
        let others = devices.filter { $0.isGoodFallback && $0.hasInput }
        var seen = self.failed
        return (chosen + devices.filter { $0.id == standard && $0.hasInput }
            + others.filter(\.isMacMicrophone) + others.filter { !$0.isBluetooth } + others)
            .filter { seen.insert($0.uid).inserted && self.hardware.isUsable($0) }
    }

    /// Returns when a device delivers audio. The old one keeps recording until then, and `isOldOneFine` keeps it for good
    /// when nothing better works.
    private func openMicrophone(isOldOneFine: Bool = false) throws {
        let began = DispatchTime.now()
        var tries: [String: (count: Int, since: DispatchTime)] = [:]
        var lastError: any Error = CaptureError.noMicrophone
        while true {
            if self.lock.withLock({ self.isEnded }) { throw CancellationError() }
            guard let device = self.candidates().first else {
                // Right after an unplug or a restart of Core Audio the list can be empty for a moment.
                guard self.watch != nil, DispatchTime.now() < began + self.timing.firstAudio else { throw lastError }
                Thread.sleep(forTimeInterval: self.timing.settle)
                continue
            }
            if isOldOneFine, device.uid == self.source?.device.uid { return }
            do {
                return try self.open(device)
            } catch CaptureError.noPermission {
                throw CaptureError.noPermission
            } catch {
                lastError = error
            }
            var attempt = tries[device.uid] ?? (0, .now())
            attempt.count += 1
            tries[device.uid] = attempt
            // Opening a headset's microphone makes it switch from music to call mode. It may refuse or change its
            // format meanwhile, so it gets some seconds. Any other device gets one more try.
            let mayRecover = device.isBluetooth ? DispatchTime.now() < attempt.since + self.timing.bluetooth : attempt.count < 2
            if !mayRecover { self.failed.insert(device.uid) }
            Thread.sleep(forTimeInterval: self.timing.settle)
        }
    }

    private func open(_ device: InputDevice) throws {
        self.opened += 1
        let number = self.opened
        while self.news.wait(timeout: .now()) == .success {} // Forget signals from earlier tries.
        let input = try self.hardware.open(device, packet: { [weak self] in self?.accept($0, from: number) },
                                           event: { [weak self] in self?.handle($0, from: number) })
        let limit = DispatchTime.now() + self.timing.firstAudio
        while !self.lock.withLock({ self.active == number || self.brokenSource == number || self.isEnded }),
              self.news.wait(timeout: limit) == .success {}
        guard self.lock.withLock({ self.active == number && self.brokenSource != number }) else {
            input.close()
            // Nothing was said yet, and the first blocks of a device that changes its format can be garbage.
            if self.source == nil, self.watch == nil {
                self.lock.withLock {
                    self.resampler = nil
                    self.buffer.clear()
                }
            }
            throw CaptureError.silent(device.name)
        }
        self.source?.input.close()
        self.source = Source(number: number, device: device, input: input)
    }

    // MARK: - While recording

    private func handle(_ event: InputEvent, from number: Int) {
        switch event {
        case .broken:
            self.lock.withLock { self.brokenSource = max(self.brokenSource, number) }
            self.news.signal()
            self.control.async { self.checkSource() }
        case .defaultChanged:
            // Someone who picked a microphone keeps it. Plugging in one device sends several events: look when they are over.
            guard self.wanted == nil else { return }
            self.control.asyncAfter(deadline: .now() + self.timing.settle) { self.checkSource() }
        }
    }

    private func startWatching() {
        let watch = DispatchSource.makeTimerSource(queue: self.control)
        watch.schedule(deadline: .now() + 1, repeating: 1)
        watch.setEventHandler { [weak self] in self?.checkSource() }
        watch.resume()
        self.watch = watch
    }

    /// Moves to another device when this one is broken, went quiet without a word, or is no longer the system's choice.
    private func checkSource() {
        guard let source, !self.lock.withLock({ self.isEnded }) else { return }
        let (isBroken, isStalled, isMute) = self.lock.withLock {
            (self.brokenSource >= source.number,
             DispatchTime.now() > self.lastArrival + self.timing.firstAudio,
             // After a display was connected, the Mac's microphone can go on with pure digital silence until it is opened again.
             source.device.isMacMicrophone && self.hasHeardSound && self.silentSeconds >= 3)
        }
        let best = self.wanted == nil ? self.candidates().first : nil
        let hasMoved = best.map { $0.uid != source.device.uid && $0.id == self.hardware.defaultInput() } ?? false
        guard isBroken || isStalled || isMute || hasMoved else { return }
        if isMute { self.lock.withLock { self.hasHeardSound = false } } // Once, not every three seconds of a real mute.
        do {
            try self.openMicrophone(isOldOneFine: !(isBroken || isStalled || isMute))
        } catch {
            guard isBroken || isStalled, !self.lock.withLock({ self.isEnded }) else { return } // The old device still works.
            self.watch?.cancel()
            self.source?.input.close()
            self.source = nil
            self.failure(error.localizedDescription)
        }
    }

    private func accept(_ packet: InputPacket, from number: Int) {
        var levels: [Float] = []
        self.lock.withLock {
            guard number >= self.active, number > self.brokenSource else { return }
            if number > self.active {
                // The first audio of a new device. A short pause keeps the words before and after the change apart.
                self.flushResampler()
                if self.buffer.count > 0 { self.buffer.append([Float](repeating: 0, count: 1600)) }
                self.active = number
                self.silentSeconds = 0
                self.news.signal()
            }
            if self.resampler?.sourceRate != packet.rate { self.resampler = Resampler(from: packet.rate) }
            self.lastArrival = .now()
            self.recordedUntil = max(self.recordedUntil, packet.end)
            var peak: Float = 0
            vDSP_maxmgv(packet.samples.baseAddress!, 1, &peak, vDSP_Length(packet.samples.count))
            if peak > 0.000_05 { (self.silentSeconds, self.hasHeardSound) = (0, true) }
            else { self.silentSeconds += Double(packet.samples.count) / packet.rate }

            let samples = self.resampler?.convert(packet.samples) ?? []
            self.buffer.append(samples)
            self.meter += samples
            while self.meter.count >= Self.meterWindow {
                levels.append(Self.level(self.meter.prefix(Self.meterWindow)))
                self.meter.removeFirst(Self.meterWindow)
            }
        }
        levels.forEach(self.level)
    }

    /// Needs `lock`.
    private func flushResampler() {
        if let resampler { self.buffer.append(resampler.finish()) }
        self.resampler = nil
    }

    /// 30 levels a second.
    private static let meterWindow = 16_000 / 30

    /// 0 for a quiet room, 1 for the loudest possible sound, even steps in dB between.
    private static func level(_ samples: ArraySlice<Float>) -> Float {
        let loudness = samples.withUnsafeBufferPointer { vDSP.rootMeanSquare($0) }
        guard loudness > 0.002 else { return 0 }
        return max(0, min(1, (20 * log10(loudness) + 55) / 55))
    }
}

/// Passes on the first answer only: the result, or what the time limit says.
private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var reply: (@Sendable (Value) -> Void)?

    init(_ reply: @escaping @Sendable (Value) -> Void) { self.reply = reply }

    @discardableResult
    func give(_ value: Value) -> Bool {
        let reply = self.lock.withLock {
            defer { self.reply = nil }
            return self.reply
        }
        reply?(value)
        return reply != nil
    }
}
