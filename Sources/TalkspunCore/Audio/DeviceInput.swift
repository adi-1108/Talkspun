// Records from one Core Audio device, through an IOProc.
//
// Why not AVAudioEngine: it sets up the output side as well and can keep a Bluetooth headset in its low-quality call
// profile, its taps deliver blocks of about 100 ms, so the end of the last word can be missing after a stop, and freeing
// it can block. An IOProc delivers every hardware block, about 10 ms, and exists only while recording.
// The approach is adapted from FluidVoice (GPLv3), DirectCoreAudioInput.swift and CoreAudioCaptureSupport.c.
import Accelerate
import AVFoundation
import CoreAudio
import Synchronization

/// A few milliseconds of mono audio from an open device.
struct InputPacket {
    var samples: UnsafeBufferPointer<Float>
    var rate: Double
    /// Host time at the end of the last sample.
    var end: UInt64
}

enum InputEvent: Sendable {
    /// The device is gone, stopped, or changed its format. It delivers nothing more.
    case broken
    /// The user picked another input device in macOS.
    case defaultChanged
}

/// What `MicrophoneCapture` needs from Core Audio. Tests replace it.
protocol InputHardware: Sendable {
    /// All devices, also those without an input.
    func devices() -> [InputDevice]
    func defaultInput() -> AudioObjectID?
    func isUsable(_ device: InputDevice) -> Bool
    /// Starts recording. `packet` runs on a private queue, in order.
    func open(_ device: InputDevice, packet: @escaping @Sendable (InputPacket) -> Void,
              event: @escaping @Sendable (InputEvent) -> Void) throws -> any OpenInput
}

protocol OpenInput: AnyObject, Sendable {
    /// Returns after the last packet was delivered.
    func close()
}

enum CaptureError: LocalizedError, Equatable {
    case noPermission
    case noMicrophone
    case silent(String)
    case refused(String, OSStatus)

    var errorDescription: String? {
        switch self {
        case .noPermission: "Talkspun may not use the microphone. Allow it in System Settings, Privacy & Security, Microphone."
        case .noMicrophone: "No microphone is available. Connect one or open your MacBook, then try again."
        case let .silent(name): "\(name) did not deliver any audio. Check the connection and try again."
        case let .refused(name, status): "\(name) could not be opened (Core Audio error \(status))."
        }
    }
}

struct CoreAudioHardware: InputHardware {
    func devices() -> [InputDevice] { CoreAudio.devices() }
    func defaultInput() -> AudioObjectID? { CoreAudio.defaultInput() }
    func isUsable(_ device: InputDevice) -> Bool { !(device.isMacMicrophone && CoreAudio.isLidClosed()) }

    func open(_ device: InputDevice, packet: @escaping @Sendable (InputPacket) -> Void,
              event: @escaping @Sendable (InputEvent) -> Void) throws -> any OpenInput {
        // Without this check macOS would show its prompt in the middle of a dictation, or record silence.
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw CaptureError.noPermission }
        return try DeviceInput(device, packet: packet, event: event)
    }
}

/// Mono samples between the audio thread and the reader, without locks or allocations. One writer, one reader.
final class SampleRing: @unchecked Sendable {
    /// 1.4 s at 96 kHz. The reader needs a block every 10 ms.
    static let capacity = 1 << 17
    private let samples = UnsafeMutablePointer<Float>.allocate(capacity: SampleRing.capacity)
    private let written = Atomic<Int>(0)
    private let consumed = Atomic<Int>(0)
    private let endTime = Atomic<UInt64>(0)
    /// Set when the device's format no longer fits. Whatever arrives after that would play at the wrong speed.
    let isShut = Atomic<Bool>(false)

    deinit { self.samples.deallocate() }

    /// Mixes all channels down to one. Runs on the audio thread. A block is lost when the reader is far behind.
    func write(_ list: UnsafePointer<AudioBufferList>, end: (Int) -> UInt64) {
        guard !self.isShut.load(ordering: .relaxed) else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        // Count frames from each buffer's own layout. During a route change the stream format can already describe
        // another layout, and the audio would come out three times too fast.
        var frames = Int.max, channels = 0
        for buffer in buffers where buffer.mData != nil && buffer.mDataByteSize > 0 && buffer.mNumberChannels > 0 {
            frames = min(frames, Int(buffer.mDataByteSize) / (4 * Int(buffer.mNumberChannels)))
            channels += Int(buffer.mNumberChannels)
        }
        guard channels > 0, frames > 0 else { return }
        let start = self.written.load(ordering: .relaxed)
        guard start + frames - self.consumed.load(ordering: .acquiring) <= Self.capacity else { return }

        var share = 1 / Float(channels)
        var done = 0
        while done < frames { // Twice when the block wraps around the end of the ring.
            let offset = (start + done) % Self.capacity
            let count = min(frames - done, Self.capacity - offset)
            vDSP_vclr(self.samples + offset, 1, vDSP_Length(count))
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mDataByteSize > 0 else { continue }
                let width = Int(buffer.mNumberChannels)
                for channel in 0..<width {
                    vDSP_vsma(data + done * width + channel, width, &share, self.samples + offset, 1,
                              self.samples + offset, 1, vDSP_Length(count))
                }
            }
            done += count
        }
        // The time goes last, so a reader that sees it also sees the samples before it.
        self.written.store(start + frames, ordering: .releasing)
        self.endTime.store(end(frames), ordering: .releasing)
    }

    func read(_ body: (UnsafeBufferPointer<Float>, UInt64) -> Void) {
        let end = self.endTime.load(ordering: .acquiring)
        let written = self.written.load(ordering: .acquiring)
        var position = self.consumed.load(ordering: .relaxed)
        while position < written {
            let offset = position % Self.capacity
            let count = min(written - position, Self.capacity - offset)
            position += count
            body(UnsafeBufferPointer(start: self.samples + offset, count: count), position == written ? end : 0)
            self.consumed.store(position, ordering: .releasing)
        }
    }
}

/// One device that is recording. Heavy work happens on `reader`, never on the audio thread.
private final class DeviceInput: OpenInput, @unchecked Sendable {
    private static let ticksPerSecond: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return 1e9 * Double(base.denom) / Double(base.numer)
    }()

    private let device: AudioObjectID
    private let format: AudioStreamBasicDescription
    private let ring = SampleRing()
    private let arrived = DispatchSemaphore(value: 0)
    private let isClosed = Atomic<Bool>(false)
    private let reader = DispatchQueue(label: "talkspun.microphone.reader", qos: .userInteractive)
    private let events = DispatchQueue(label: "talkspun.microphone.events", qos: .userInteractive)
    private var proc: AudioDeviceIOProcID?
    /// Core Audio finds a listener again by its block, so the same object is kept.
    private var listeners: [(object: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []

    init(_ device: InputDevice, packet: @escaping @Sendable (InputPacket) -> Void,
         event: @escaping @Sendable (InputEvent) -> Void) throws {
        guard CoreAudio.isAlive(device.id), let format = CoreAudio.format(of: device.id), format.mSampleRate > 0 else {
            throw CaptureError.refused(device.name, kAudioHardwareBadDeviceError)
        }
        // Core Audio always hands 32-bit floats to an IOProc, unless another app has taken the device for itself.
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            throw CaptureError.refused(device.name, kAudioDeviceUnsupportedFormatError)
        }
        self.device = device.id
        self.format = format
        self.listen(event)

        let rate = format.mSampleRate
        var status = AudioDeviceCreateIOProcIDWithBlock(&self.proc, device.id, nil) { [ring, arrived] _, input, time, _, _ in
            // Holds nothing but the ring: a device that fails to stop may call this once more after `close`.
            let begin = time.pointee.mFlags.contains(.hostTimeValid) ? time.pointee.mHostTime : mach_absolute_time()
            ring.write(input) { begin + UInt64(Double($0) / rate * Self.ticksPerSecond) }
            arrived.signal()
        }
        if status == noErr { status = AudioDeviceStart(device.id, self.proc) }
        // A Bluetooth headset may have switched its profile between the first look and now.
        if status == noErr, !self.formatStillFits { status = kAudioDeviceUnsupportedFormatError }
        guard status == noErr else {
            self.close()
            throw CaptureError.refused(device.name, status)
        }
        self.reader.async { [ring, arrived, self] in
            var hasBroken = false
            while true {
                let isLast = self.isClosed.load(ordering: .acquiring)
                let isShut = ring.isShut.load(ordering: .acquiring)
                ring.read { packet(InputPacket(samples: $0, rate: rate, end: $1)) }
                if isLast { return }
                // Told here and not by the listener, so what was recorded before the break is handed over first.
                if isShut, !hasBroken {
                    hasBroken = true
                    event(.broken)
                }
                _ = arrived.wait(timeout: .now() + 0.1)
            }
        }
    }

    private var formatStillFits: Bool {
        guard CoreAudio.isAlive(self.device), let now = CoreAudio.format(of: self.device) else { return false }
        return now.mSampleRate == self.format.mSampleRate && now.mFormatFlags == self.format.mFormatFlags
            && now.mChannelsPerFrame == self.format.mChannelsPerFrame && now.mBitsPerChannel == self.format.mBitsPerChannel
    }

    func close() {
        for listener in self.listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, self.events, listener.block)
        }
        self.listeners = []
        if let proc {
            // Waits for the audio thread to leave the block, so everything recorded is in the ring afterwards.
            AudioDeviceStop(self.device, proc)
            AudioDeviceDestroyIOProcID(self.device, proc)
        }
        self.proc = nil
        self.ring.isShut.store(true, ordering: .relaxed)
        self.isClosed.store(true, ordering: .releasing)
        self.arrived.signal()
        self.reader.sync {}
    }

    private func listen(_ event: @escaping @Sendable (InputEvent) -> Void) {
        func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ changed: @escaping @Sendable () -> Void) {
            var address = address
            let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            if AudioObjectAddPropertyListenerBlock(object, &address, self.events, block) == noErr {
                self.listeners.append((object, address, block))
            }
        }
        let broken: @Sendable () -> Void = { [weak self] in
            self?.ring.isShut.store(true, ordering: .releasing)
            self?.arrived.signal()
        }
        for address in [CoreAudio.address(kAudioDevicePropertyDeviceIsAlive),
                        CoreAudio.address(kAudioDevicePropertyNominalSampleRate),
                        CoreAudio.address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)] {
            add(self.device, address) { [weak self] in
                // Core Audio also reports changes that leave the format as it was.
                if self?.formatStillFits == false { broken() }
            }
        }
        add(self.device, CoreAudio.address(kAudioDevicePropertyIOStoppedAbnormally), broken)
        add(CoreAudio.system, CoreAudio.address(kAudioHardwarePropertyServiceRestarted), broken)
        add(CoreAudio.system, CoreAudio.address(kAudioHardwarePropertyDefaultInputDevice)) { event(.defaultChanged) }
    }
}
