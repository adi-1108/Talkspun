// The microphone logic against made-up devices. No test here opens a real microphone.
import CoreAudio
import Foundation
import Testing
@testable import TalkspunCore

private final class FakeInput: OpenInput, @unchecked Sendable {
    let device: InputDevice
    let rate: Double
    private let queue = DispatchQueue(label: "fake input")
    private let packet: @Sendable (InputPacket) -> Void
    let event: @Sendable (InputEvent) -> Void
    private(set) var isClosed = false
    /// What the hardware still holds when it is told to stop.
    var tail: [Float] = []

    init(_ device: InputDevice, rate: Double, packet: @escaping @Sendable (InputPacket) -> Void,
         event: @escaping @Sendable (InputEvent) -> Void) {
        (self.device, self.rate, self.packet, self.event) = (device, rate, packet, event)
    }

    func send(_ samples: [Float], end: UInt64 = mach_absolute_time()) {
        self.queue.async { samples.withUnsafeBufferPointer { self.packet(InputPacket(samples: $0, rate: self.rate, end: end)) } }
    }

    func fail() { self.queue.async { self.event(.broken) } }

    func close() {
        guard !self.isClosed else { return }
        if !self.tail.isEmpty { self.send(self.tail) }
        self.queue.sync {}
        self.isClosed = true
    }
}

private final class FakeHardware: InputHardware, @unchecked Sendable {
    struct Behavior {
        var rate = 48_000.0
        /// Tries that fail before it works.
        var refusals = 0
        /// Opens, but never delivers anything.
        var isDead = false
        var hang = 0.0
        /// Sends some garbage and changes its format while it opens, this many times.
        var formatChanges = 0
    }

    private let lock = NSLock()
    private var listed: [InputDevice]
    private var standard: AudioObjectID?
    private var behaviors: [String: Behavior] = [:]
    private var all: [FakeInput] = []

    init(_ devices: [InputDevice], standard: InputDevice?) { (self.listed, self.standard) = (devices, standard?.id) }

    var opened: [FakeInput] { self.lock.withLock { self.all } }
    func set(_ behavior: Behavior, for device: InputDevice) { self.lock.withLock { self.behaviors[device.uid] = behavior } }
    func unplug(_ device: InputDevice, standard: InputDevice?) {
        self.lock.withLock { self.listed.removeAll { $0 == device }; self.standard = standard?.id }
    }
    func plugIn(_ device: InputDevice) { self.lock.withLock { self.listed.append(device); self.standard = device.id } }

    func devices() -> [InputDevice] { self.lock.withLock { self.listed } }
    func defaultInput() -> AudioObjectID? { self.lock.withLock { self.standard } }
    func isUsable(_ device: InputDevice) -> Bool { true }

    func open(_ device: InputDevice, packet: @escaping @Sendable (InputPacket) -> Void,
              event: @escaping @Sendable (InputEvent) -> Void) throws -> any OpenInput {
        let behavior = self.lock.withLock { self.behaviors[device.uid] ?? Behavior() }
        if behavior.hang > 0 { Thread.sleep(forTimeInterval: behavior.hang) }
        if behavior.refusals > 0 {
            self.lock.withLock { self.behaviors[device.uid]!.refusals -= 1 }
            throw CaptureError.refused(device.name, -1)
        }
        let input = FakeInput(device, rate: behavior.rate, packet: packet, event: event)
        self.lock.withLock { self.all.append(input) }
        if behavior.formatChanges > 0 {
            self.lock.withLock { self.behaviors[device.uid]!.formatChanges -= 1 }
            input.send([Float](repeating: 0.9, count: 512))
            event(.broken)
        } else if !behavior.isDead {
            input.send([0])
        }
        return input
    }
}

private let mac = InputDevice(id: 1, uid: "mac", name: "MacBook Microphone")
private let usb = InputDevice(id: 2, uid: "usb", name: "Studio Mic", transport: kAudioDeviceTransportTypeUSB)
private let buds = InputDevice(id: 3, uid: "buds", name: "Buds", transport: kAudioDeviceTransportTypeBluetooth)
private let loopback = InputDevice(id: 4, uid: "loop", name: "Loopback", transport: kAudioDeviceTransportTypeVirtual)
private let mixed = InputDevice(id: 5, uid: "mix", name: "Aggregate", transport: kAudioDeviceTransportTypeAggregate)

private let quick = MicrophoneCapture.Timing(firstAudio: 0.15, settle: 0.02, bluetooth: 0.6, startLimit: 1.5, stopLimit: 1)

private func tone(_ count: Int, rate: Double, hertz: Double = 440) -> [Float] {
    (0..<count).map { Float(0.4 * sin(2 * .pi * hertz * Double($0) / rate)) }
}

private func until(_ limit: Double = 10, _ condition: () -> Bool) async throws {
    let end = Date.now + limit
    while !condition(), Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
    #expect(condition())
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { self.lock.withLock { self.values.append(value) } }
    var all: [String] { self.lock.withLock { self.values } }
}

@Suite(.serialized) struct AudioCaptureTests {
    private func start(_ hardware: FakeHardware, _ microphone: String? = nil, failures: Counter = Counter(),
                       levels: Counter = Counter(), timing: MicrophoneCapture.Timing = quick) async throws -> MicrophoneCapture {
        let capture = MicrophoneCapture(hardware: hardware, timing: timing)
        _ = try await capture.start(microphoneID: microphone, level: { levels.add("\($0)") }, failure: { failures.add($0) })
        return capture
    }

    /// A driver can hang for seconds. Whoever cancelled wants to talk again now.
    @Test func stoppingAnswersAStartThatHangs() async throws {
        let hardware = FakeHardware([mac], standard: mac)
        hardware.set(.init(hang: 3), for: mac)
        let capture = MicrophoneCapture(hardware: hardware, timing: quick)
        let opening = Task { try await capture.start(microphoneID: nil, level: { _ in }, failure: { _ in }) }
        try await Task.sleep(for: .milliseconds(50))
        async let samples = capture.stop()
        await #expect(throws: CancellationError.self) { _ = try await opening.value }
        #expect(hardware.opened.isEmpty) // The driver still hangs. No clock here: a busy Mac can take a second for anything.
        #expect(await samples.allSatisfy { $0 == 0 })
        try await until { hardware.opened.first?.isClosed == true }
    }

    @Test func returnsEverySampleUpToTheLastPartialBlock() async throws {
        let hardware = FakeHardware([mac], standard: mac)
        let capture = try await self.start(hardware)
        let input = try #require(hardware.opened.first)
        // 1.5 s in hardware blocks, then 37 samples that never filled a block, which only arrive while stopping.
        let speech = tone(72_037, rate: 48_000)
        for position in stride(from: 0, to: 72_000, by: 480) { input.send(Array(speech[position..<(position + 480)])) }
        input.tail = Array(speech[72_000...])
        let result = await capture.stop()

        let resampler = try #require(Resampler(from: 48_000))
        let expected = ([0] + speech).withUnsafeBufferPointer(resampler.convert) + resampler.finish()
        #expect(result.count == expected.count)
        #expect(abs(result.count - 72_038 / 3) <= 1)
        #expect(zip(result, expected).allSatisfy { abs($0 - $1) < 1e-5 })
        #expect(input.isClosed)
    }

    @Test func waitsForTheBlockThatHoldsTheLastSound() async throws {
        let hardware = FakeHardware([mac], standard: mac)
        hardware.set(.init(rate: 16_000), for: mac)
        let capture = try await self.start(hardware)
        let input = try #require(hardware.opened.first)
        input.send(tone(1600, rate: 16_000))
        // The key goes up now. The block that covers this moment is delivered 30 ms later.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { input.send([Float](repeating: 0.25, count: 160)) }
        let result = await capture.stop()
        #expect(result.count == 1 + 1600 + 160)
        #expect(result.last == 0.25)
    }

    @Test func picksTheChosenMicrophoneAndFallsBackToTheSystemDefault() async throws {
        let hardware = FakeHardware([loopback, mac, usb], standard: mac)
        _ = await (try self.start(hardware, "usb")).stop()
        #expect(hardware.opened.last?.device == usb)
        _ = await (try self.start(hardware, "gone")).stop()
        #expect(hardware.opened.last?.device == mac)
        hardware.set(.init(isDead: true), for: mac)
        _ = await (try self.start(hardware)).stop()
        #expect(hardware.opened.last?.device == usb) // Never the silent loopback device.
    }

    @Test func movesOnWhenTheMicrophoneIsUnplugged() async throws {
        let failures = Counter()
        let hardware = FakeHardware([mac, usb], standard: mac)
        hardware.set(.init(rate: 44_100), for: usb)
        hardware.set(.init(rate: 16_000), for: mac)
        let capture = try await self.start(hardware, "usb", failures: failures)
        let first = try #require(hardware.opened.first)
        first.send(tone(44_099, rate: 44_100))
        hardware.unplug(usb, standard: mac)
        first.fail()
        try await until { hardware.opened.count == 2 && first.isClosed }
        hardware.opened[1].send([Float](repeating: 0.5, count: 8000))
        let result = await capture.stop()
        // One second, a tenth of silence at the seam, the first sample of the new device and half a second more.
        #expect(abs(result.count - (16_000 + 1600 + 1 + 8000)) <= 1)
        #expect(result.suffix(8000).allSatisfy { $0 == 0.5 })
        #expect(result.dropLast(8001).suffix(1600).allSatisfy { $0 == 0 })
        #expect(failures.all.isEmpty)
    }

    @Test func noticesADeviceThatGoesQuietWithoutAWord() async throws {
        let hardware = FakeHardware([mac, usb], standard: mac)
        let capture = try await self.start(hardware, "usb")
        hardware.set(.init(isDead: true), for: usb)
        try await until { hardware.opened.last?.device == mac }
        _ = await capture.stop()
    }

    @Test func reportsOnceWhenNoMicrophoneIsLeftAndKeepsTheAudio() async throws {
        let failures = Counter()
        let hardware = FakeHardware([mac], standard: mac)
        hardware.set(.init(rate: 16_000), for: mac)
        let capture = try await self.start(hardware, failures: failures)
        let input = try #require(hardware.opened.first)
        input.send(tone(4000, rate: 16_000))
        hardware.unplug(mac, standard: nil)
        for _ in 0..<3 { input.fail() }
        try await until { !failures.all.isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures.all == [CaptureError.noMicrophone.localizedDescription])
        #expect(await capture.stop().count == 4001)
    }

    @Test func givesABluetoothHeadsetTimeToSwitchItsProfile() async throws {
        let hardware = FakeHardware([mac, buds], standard: mac)
        hardware.set(.init(rate: 16_000, refusals: 2, formatChanges: 2), for: buds)
        let capture = try await self.start(hardware, "buds")
        try await until { hardware.opened.count == 3 }
        #expect(hardware.opened.allSatisfy { $0.device == buds })
        hardware.opened[2].send(tone(1600, rate: 16_000))
        let result = await capture.stop()
        #expect(result.count == 1601)
        #expect(result.allSatisfy { $0 < 0.5 }) // Nothing of the garbage from before the change.
    }

    @Test func aHeadsetThatNeverAnswersDoesNotBlockTheMac() async throws {
        let hardware = FakeHardware([mac, buds], standard: buds)
        hardware.set(.init(isDead: true), for: buds)
        _ = await (try self.start(hardware)).stop()
        #expect(hardware.opened.last?.device == mac)
        #expect(hardware.opened.dropLast().allSatisfy { $0.isClosed })
    }

    @Test func followsTheSystemDefaultUnlessAMicrophoneWasChosen() async throws {
        let hardware = FakeHardware([mac], standard: mac)
        let capture = try await self.start(hardware)
        hardware.plugIn(usb)
        for _ in 0..<4 { hardware.opened[0].event(.defaultChanged) }
        try await until { hardware.opened.count == 2 && hardware.opened[0].isClosed }
        #expect(hardware.opened[1].device == usb)
        _ = await capture.stop()

        let chosen = FakeHardware([mac], standard: mac)
        let second = try await self.start(chosen, "mac")
        chosen.plugIn(usb)
        chosen.opened[0].event(.defaultChanged)
        try await Task.sleep(for: .milliseconds(150))
        #expect(chosen.opened.count == 1)
        _ = await second.stop()
    }

    @Test func aBrokenNewDefaultLeavesTheOldMicrophoneRunning() async throws {
        let failures = Counter()
        let hardware = FakeHardware([mac], standard: mac)
        let capture = try await self.start(hardware, failures: failures)
        hardware.set(.init(refusals: 100), for: usb)
        hardware.plugIn(usb)
        hardware.opened[0].event(.defaultChanged)
        try await Task.sleep(for: .milliseconds(500))
        #expect(hardware.opened.map(\.device) == [mac])
        #expect(hardware.opened[0].isClosed == false)
        #expect(failures.all.isEmpty)
        _ = await capture.stop()
    }

    @Test func stoppingWhileStartingCancelsAndCloses() async throws {
        let hardware = FakeHardware([mac], standard: mac)
        hardware.set(.init(isDead: true), for: mac)
        var slow = quick
        (slow.firstAudio, slow.startLimit) = (20, 30)
        let capture = MicrophoneCapture(hardware: hardware, timing: slow)
        let starting = Task { try await capture.start(microphoneID: nil, level: { _ in }, failure: { _ in }) }
        try await until { hardware.opened.count == 1 }
        let began = Date.now
        #expect(await capture.stop().isEmpty)
        await #expect(throws: CancellationError.self) { _ = try await starting.value }
        #expect(Date.now.timeIntervalSince(began) < 5)
        #expect(hardware.opened.allSatisfy { $0.isClosed })
    }

    @Test func aDriverThatHangsDoesNotHangTheApp() async throws {
        let hardware = FakeHardware([mac], standard: mac)
        hardware.set(.init(hang: 1), for: mac)
        var strict = quick
        strict.startLimit = 0.2
        await #expect(throws: CaptureError.self) { _ = try await self.start(hardware, timing: strict) }
        // When the driver comes back, nothing may go on recording.
        try await until { hardware.opened.first?.isClosed == true }
    }

    @Test func levelsStartWithTheAudioAndStayInRange() async throws {
        let levels = Counter()
        let hardware = FakeHardware([mac], standard: mac)
        hardware.set(.init(rate: 16_000), for: mac)
        let capture = try await self.start(hardware, levels: levels)
        #expect(levels.all.isEmpty)
        hardware.opened[0].send([Float](repeating: 0, count: 8000))
        hardware.opened[0].send(tone(8000, rate: 16_000))
        _ = await capture.stop()
        let values = levels.all.compactMap(Float.init)
        #expect(values.count == 30)
        #expect(values.first == 0 && values.allSatisfy { (0...1).contains($0) })
        #expect(values.last ?? 0 > 0.75)
    }

    @Test func listsWhatAPersonWouldPick() {
        let hardware = FakeHardware([usb, mixed, loopback, mac], standard: mac)
        #expect(MicrophoneCapture(hardware: hardware).microphones().map(\.id) == ["loop", "mac", "usb"])
    }
}

@Suite struct AudioRingTests {
    @Test func mixesChannelsAndSurvivesTheWrap() {
        let ring = SampleRing()
        var received: [Float] = [], lastEnd: UInt64 = 0, blocks = 0
        // Three channels in two buffers, as some microphone arrays deliver them. 1.5 times around the ring.
        while blocks * 1000 < SampleRing.capacity * 3 / 2 {
            var pair = (0..<1000).flatMap { frame -> [Float] in [Float(blocks + frame), Float(blocks + frame) * 2] }
            var single = (0..<1000).map { Float(blocks + $0) * 3 }
            pair.withUnsafeMutableBytes { a in
                single.withUnsafeMutableBytes { b in
                    let list = AudioBufferList.allocate(maximumBuffers: 2)
                    defer { free(list.unsafeMutablePointer) }
                    list[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(a.count), mData: a.baseAddress)
                    list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(b.count), mData: b.baseAddress)
                    ring.write(list.unsafePointer) { UInt64(blocks * 1000 + $0) }
                }
            }
            blocks += 1
            ring.read { received += $0; lastEnd = max(lastEnd, $1) }
        }
        #expect(received.count == blocks * 1000)
        #expect(lastEnd == UInt64(received.count))
        #expect(received.enumerated().allSatisfy { abs($1 - Float($0 / 1000 + $0 % 1000) * 2) < 0.01 })
    }
}
