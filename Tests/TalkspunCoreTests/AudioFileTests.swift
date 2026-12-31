// Reads files written here in every common format, so nothing has to be stored in the repository.
import AVFoundation
import Foundation
import Testing
@testable import TalkspunCore

@Suite struct AudioFileTests {
    private static let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appending(path: "talkspun-audio-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// A tone on the left and another one, half as loud, on every other channel.
    private func write(_ name: String, _ settings: [String: Any], seconds: Double = 1.5) throws -> URL {
        let url = Self.folder.appending(path: name)
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * format.sampleRate)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) {
                buffer.floatChannelData![channel][frame] = Self.sound(Double(frame) / format.sampleRate, channel: channel)
            }
        }
        try file.write(from: buffer)
        return url
    }

    private static func sound(_ time: Double, channel: Int) -> Float {
        channel == 0 ? Float(0.5 * sin(2 * .pi * 300 * time)) : Float(0.25 * sin(2 * .pi * 700 * time))
    }

    private static func pcm(_ rate: Double, _ channels: Int, bits: Int = 16) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: bits]
    }

    @Test(arguments: [
        ("a.wav", pcm(44_100, 2)), ("b.aiff", pcm(48_000, 1, bits: 24)), ("c.caf", pcm(8000, 1)), ("d.wav", pcm(96_000, 2, bits: 24)),
        ("e.flac", [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 48_000.0, AVNumberOfChannelsKey: 2]),
        ("f.m4a", [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]),
        ("g.m4a", [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 48_000.0, AVNumberOfChannelsKey: 1]),
    ] as [(String, [String: Any])]) func readsAsSixteenKilohertzMono(name: String, settings: [String: Any]) async throws {
        let samples = try await AudioFile.samples(of: self.write(name, settings))
        // On macOS 26 the last FLAC block of 4,608 frames comes filled up with silence, on macOS 27 it is cut to length.
        #expect((23_960...(name == "e.flac" ? 24_040 + 4608 / 3 : 24_040)).contains(samples.count))
        #expect(samples.dropFirst(24_040).allSatisfy { abs($0) < 0.001 })
        let channels = settings[AVNumberOfChannelsKey] as! Int
        let worst = (2000..<22_000).map { index in
            let time = Double(index) / 16_000
            let expected = (0..<channels).map { Self.sound(time, channel: $0) }.reduce(0, +) / Float(channels)
            return abs(samples[index] - expected)
        }.max()!
        #expect(worst < (name == "f.m4a" ? 0.03 : 0.001), "\(name): \(worst)")
    }

    @Test func leavesSixteenKilohertzMonoAsItIs() async throws {
        let url = try self.write("same.wav", Self.pcm(16_000, 1))
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let exact = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        #expect(try await AudioFile.samples(of: url) == exact)
    }

    /// Reading waits for the system, and once took every thread the system needed to answer. Then the whole app stood still.
    @Test func readsMoreFilesAtOnceThanThereAreCores() async throws {
        let url = try self.write("many.wav", Self.pcm(44_100, 2))
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<(3 * ProcessInfo.processInfo.activeProcessorCount) { group.addTask { try await AudioFile.samples(of: url).count } }
            for try await count in group { #expect(abs(count - 24_000) <= 40) }
        }
    }

    @Test func saysWhatIsWrongWithAFile() async throws {
        let text = Self.folder.appending(path: "notes.wav")
        try Data("not a recording".utf8).write(to: text)
        await #expect(throws: AudioFile.Problem.unreadable("notes.wav")) { try await AudioFile.samples(of: text) }
        await #expect(throws: AudioFile.Problem.unreadable("gone.mp3")) {
            try await AudioFile.samples(of: Self.folder.appending(path: "gone.mp3"))
        }
        // Never the network, whatever it is given.
        await #expect(throws: AudioFile.Problem.self) { try await AudioFile.samples(of: URL(string: "https://127.0.0.1:9/a.mp3")!) }
    }
}
