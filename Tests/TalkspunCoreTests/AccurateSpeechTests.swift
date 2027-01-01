// Apple's transcriber beside TinyASR. Whatever Apple does, no dictation is lost. The last tests need both real models:
//   TALKSPUN_MODELS=<folder with the packs> swift test --filter AccurateSpeech
import Foundation
import TalkspunModel
import Testing
@testable import TalkspunCore

private final class Tiny: LanguageHearing, @unchecked Sendable {
    var canHearEnglish = true
    var language = "en"
    var text = "tiny"
    var error: (any Error)?
    private(set) var cancelled: [Int] = []
    func language(of samples: [Float]) async throws -> String { self.language }
    func prepare(packs: [String], muted: Set<String>) async throws {}
    func listen(for words: [String]) {}
    func warmUp() {}
    func begin(utterance: Int, buffer: SampleBuffer) {}
    func preview(_ samples: [Float]) async -> String? { "tiny draft" }
    func finish(utterance: Int, samples: [Float]) async throws -> RecognizedSpeech {
        if let error { throw error }
        return RecognizedSpeech(text: self.text, packID: "en-ru-uk", language: self.language)
    }
    func cancel(utterance: Int) { self.cancelled.append(utterance) }
    func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> RecognizedSpeech {
        RecognizedSpeech(text: self.text.isEmpty ? "" : "tiny file", language: self.language)
    }
}

private final class Apple: EnglishListening, EnglishRecording, @unchecked Sendable {
    var text = "apple"
    var error: (any Error)?
    /// Keeps going when it is cancelled, like a system service that hangs.
    var decoding: Duration = .zero
    private(set) var started = 0
    private(set) var cancelled = 0

    private func answer() async throws -> String {
        let end = ContinuousClock.now + self.decoding
        while ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        if let error { throw error }
        return self.text
    }
    func listen(to buffer: SampleBuffer) -> any EnglishRecording { self.started += 1; return self }
    func finish(_ samples: [Float]) async throws -> String { try await self.answer() }
    func cancel() { self.cancelled += 1 }
    func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> String {
        self.started += 1
        return try await self.answer()
    }
}

@Suite struct AccurateSpeechTests {
    private struct Broken: Error {}
    private static let samples = [Float](repeating: 0.1, count: 16_000)

    private func dictate(_ tiny: Tiny, _ apple: Apple, isOn: Bool = true) async throws -> RecognizedSpeech {
        let speech = AccurateSpeech(tiny, english: apple, patience: .milliseconds(80))
        speech.isAccurate = isOn
        speech.begin(utterance: 1, buffer: SampleBuffer())
        return try await speech.finish(utterance: 1, samples: Self.samples)
    }

    @Test func appleWritesEnglish() async throws {
        let apple = Apple()
        #expect(try await self.dictate(Tiny(), apple) == RecognizedSpeech(text: "apple", language: "en"))
        #expect(apple.started == 1)
    }

    @Test func offMeansOff() async throws {
        let apple = Apple()
        #expect(try await self.dictate(Tiny(), apple, isOn: false).text == "tiny")
        let speech = AccurateSpeech(Tiny(), english: apple)
        #expect(try await speech.transcribe(Self.samples, progress: nil).text == "tiny file")
        #expect(apple.started == 0)
    }

    @Test func otherLanguagesStayWithTinyASR() async throws {
        let tiny = Tiny(), apple = Apple()
        tiny.language = "ru"
        let heard = try await self.dictate(tiny, apple)
        #expect(heard.text == "tiny" && heard.language == "ru" && apple.cancelled > 0)
        tiny.canHearEnglish = false
        _ = try await self.dictate(tiny, apple)
        #expect(apple.started == 1) // Only the first time.
    }

    @Test func noWordsAreLostWhenAppleFails() async throws {
        let broken = Apple(), silent = Apple(), slow = Apple()
        broken.error = Broken()
        silent.text = " . "
        slow.decoding = .seconds(5)
        for apple in [broken, silent, slow] {
            let start = ContinuousClock.now
            #expect(try await self.dictate(Tiny(), apple).text == "tiny")
            #expect(ContinuousClock.now - start < .seconds(3) && apple.cancelled > 0)
        }
    }

    /// Apple writes "I" or "Yeah, it's" for a fan or an empty room.
    @Test func wordsOnlyAppleHearsAreNotWritten() async throws {
        let tiny = Tiny(), apple = Apple()
        tiny.text = ""
        #expect(try await self.dictate(tiny, apple).text == "")
        let speech = AccurateSpeech(tiny, english: apple)
        speech.isAccurate = true
        #expect(try await speech.transcribe(Self.samples, progress: nil).text == "")
    }

    @Test func cancellingStopsBoth() async {
        let tiny = Tiny(), apple = Apple(), speech = AccurateSpeech(tiny, english: apple)
        speech.isAccurate = true
        speech.begin(utterance: 1, buffer: SampleBuffer())
        speech.cancel(utterance: 1)
        #expect(tiny.cancelled == [1] && apple.cancelled == 1)
        // A recording that was never finished ends with the next one.
        speech.begin(utterance: 2, buffer: SampleBuffer())
        speech.begin(utterance: 3, buffer: SampleBuffer())
        #expect(apple.cancelled == 2)
    }

    @Test func errorsOfTinyASRStopApple() async {
        let tiny = Tiny(), apple = Apple()
        tiny.error = Broken()
        await #expect(throws: Broken.self) { try await self.dictate(tiny, apple) }
        #expect(apple.cancelled > 0)
    }

    @Test func filesUseAppleToo() async throws {
        let tiny = Tiny(), apple = Apple(), speech = AccurateSpeech(tiny, english: apple)
        speech.isAccurate = true
        #expect(try await speech.transcribe(Self.samples, progress: nil).text == "apple")
        apple.error = Broken()
        #expect(try await speech.transcribe(Self.samples, progress: nil).text == "tiny file")
        apple.error = nil
        tiny.language = "ru"
        #expect(try await speech.transcribe(Self.samples, progress: nil).text == "tiny file")
    }
}

@Suite(.serialized, .enabled(if: models != nil), .enabled("needs Apple's English model") { await AppleSpeech.state() == .ready })
struct AccurateSpeechModelTests {
    private func speech() async throws -> AccurateSpeech {
        let speech = AccurateSpeech(TinySpeech(models: try #require(models)))
        try await speech.prepare(packs: ["en-ru-uk"], muted: ["ru", "uk"])
        speech.isAccurate = true
        return speech
    }

    @Test func aRecordingAndAFileReadTheSame() async throws {
        let speech = try await self.speech()
        let samples = try await spoken("The garden gate was open, so the neighbours walked in and sat down by the pond.")
        let buffer = SampleBuffer()
        speech.begin(utterance: 1, buffer: buffer)
        for from in stride(from: 0, to: samples.count, by: 4_000) {
            buffer.append(Array(samples[from..<min(samples.count, from + 4_000)]))
            try await Task.sleep(for: .milliseconds(20))
        }
        let heard = try await speech.finish(utterance: 1, samples: samples)
        #expect(heard.packID == nil) // Apple wrote it.
        #expect(heard.text.lowercased().contains("garden gate was open") && heard.text.lowercased().contains("by the pond"))
        #expect(try await speech.transcribe(samples, progress: nil).text == heard.text)
    }

    @Test func silenceAndNoiseHaveNoWords() async throws {
        let speech = try await self.speech()
        var random = SystemRandomNumberGenerator()
        for level in [Float(0), 0.002, 0.03, 0.03, 0.03, 0.1, 0.1, 0.1] {
            let samples = (0..<64_000).map { _ in Float.random(in: -1...1, using: &random) * level }
            #expect(try await speech.finish(utterance: 1, samples: samples).text == "")
            #expect(try await speech.transcribe(samples, progress: nil).text == "")
        }
    }

    @Test func russianIsNotWrittenInEnglish() async throws {
        let speech = try await self.speech()
        try await speech.prepare(packs: ["en-ru-uk"], muted: [])
        let samples = try await spoken("Сегодня хорошая погода, и мы пойдём гулять в парк.", voice: "Milena")
        guard !samples.isEmpty else { return }
        #expect(try await speech.finish(utterance: 1, samples: samples).language == "ru")
    }
}

/// Spoken by macOS into a file. Nothing is heard. Empty when the voice is missing.
private func spoken(_ text: String, voice: String = "Samantha") async throws -> [Float] {
    let file = FileManager.default.temporaryDirectory.appending(path: "talkspun-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: file) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    process.arguments = ["-v", voice, "-o", file.path, "--data-format=LEI16@16000", text]
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? try await AudioFile.samples(of: file) : []
}
