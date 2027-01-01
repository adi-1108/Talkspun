// The whole dictation flow with stand-ins for the microphone, the models and the other apps.
import Foundation
import TalkspunModel
import TalkspunUI
import Testing
@testable import Talkspun

private final class Microphone: AudioCapturing, @unchecked Sendable {
    var samples = [Float](repeating: 0.1, count: 32_000)
    var opening: Duration = .zero
    var error: (any Error)?
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var isOpen = false
    private(set) var failure: (@Sendable (String) -> Void)?

    func microphones() -> [TalkspunModel.Microphone] { [] }
    func start(microphoneID: String?, level: @escaping @Sendable (Float) -> Void,
               failure: @escaping @Sendable (String) -> Void) async throws -> SampleBuffer {
        self.starts += 1
        self.failure = failure
        // Like the real one, which gives up opening as soon as it is told to stop.
        let stops = self.stops, end = ContinuousClock.now + self.opening
        while ContinuousClock.now < end, self.stops == stops { try await Task.sleep(for: .milliseconds(5)) }
        if self.opening > .zero, self.stops != stops { throw CancellationError() }
        if let error { throw error }
        self.isOpen = true
        let buffer = SampleBuffer()
        buffer.append(self.samples)
        level(0.5)
        return buffer
    }
    func stop() async -> [Float] {
        self.stops += 1
        self.isOpen = false
        return self.samples
    }
}

private final class Speech: SpeechRecognizing, @unchecked Sendable {
    var text = "um hello there"
    var error: (any Error)?
    var decoding: Duration = .zero
    private(set) var cancelled: [Int] = []
    func prepare(packs: [String], muted: Set<String>) async throws {}
    func listen(for words: [String]) {}
    func warmUp() {}
    func begin(utterance: Int, buffer: SampleBuffer) {}
    func preview(_ samples: [Float]) async -> String? { "hello" }
    func finish(utterance: Int, samples: [Float]) async throws -> RecognizedSpeech {
        if self.decoding > .zero { try await Task.sleep(for: self.decoding) }
        if let error { throw error }
        return RecognizedSpeech(text: self.text, packID: "en-ru-uk", language: "en")
    }
    func cancel(utterance: Int) { self.cancelled.append(utterance) }
    func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> RecognizedSpeech {
        RecognizedSpeech(text: self.text)
    }
}

private final class Finisher: TextFinishing, @unchecked Sendable {
    func warmUp() {}
    private(set) var languages: [String?] = []
    func finish(_ heard: String, language: String?, destination: Destination, vocabulary: [VocabularyEntry], preferences: Preferences) -> String {
        self.languages.append(language)
        return heard.replacingOccurrences(of: "um ", with: "").capitalized
    }
}

private final class Inserter: TextInserting, @unchecked Sendable {
    var destination = Destination(appName: "Notes", bundleID: "com.example.notes")
    var outcome = InsertOutcome.inserted
    var pasting: Duration = .zero
    private(set) var inserted: [String] = []
    func currentDestination() async -> Destination { self.destination }
    func insert(_ text: String, into destination: Destination) async -> InsertOutcome {
        let outcome = self.outcome
        self.inserted.append(text)
        try? await Task.sleep(for: self.pasting)
        return outcome
    }
}

private final class Store: TranscriptStoring, @unchecked Sendable {
    private(set) var records: [TranscriptRecord] = []
    func add(_ record: TranscriptRecord) throws { self.records.append(record) }
    func search(_ query: String, limit: Int, offset: Int) throws -> [TranscriptRecord] { self.records }
    func delete(_ ids: [UUID]) throws {}
    func deleteAll() throws {}
    func stats(now: Date) throws -> UsageStats { UsageStats() }
}

private struct Broken: LocalizedError { var errorDescription: String? { "It broke" } }

private struct Bench {
    let model = AppModel()
    let microphone = Microphone()
    let speech = Speech()
    let inserter = Inserter()
    let store = Store()
    let finisher = Finisher()
    let dictation: Dictation

    init(ready: Bool = true) {
        self.model.microphone = ready ? .granted : .denied
        self.model.packs = [LanguagePack(id: "en-ru-uk", languages: ["English"], downloadBytes: 1, state: .ready)]
        self.dictation = Dictation(
            model: self.model,
            parts: .init(audio: self.microphone, speech: self.speech, finisher: self.finisher, inserter: self.inserter, store: self.store),
            ownBundleID: "own.app"
        )
    }

    func inserterHas(_ count: Int) async -> Bool {
        for _ in 0..<200 where self.inserter.inserted.count < count { try? await Task.sleep(for: .milliseconds(5)) }
        return self.inserter.inserted.count == count
    }
}

@Suite struct DictationTests {
    @Test func deliversAndSaves() async {
        let bench = Bench()
        await bench.dictation.start()?.value
        #expect(bench.model.phase == .listening)
        await bench.dictation.stop()?.value
        #expect(bench.model.phase == .idle)
        #expect(bench.inserter.inserted == ["Hello There"])
        #expect(bench.store.records.map(\.heard) == ["um hello there"])
        #expect(bench.store.records.first?.place == "Notes")
        #expect(bench.model.latest?.text == "Hello There")
        #expect(bench.finisher.languages == ["en"])
        #expect(bench.microphone.starts == 1 && bench.microphone.stops == 1)
    }

    /// Both events can wait in line while the main thread is busy.
    @Test func aReleaseRightAfterThePressIsNotLost() async {
        let bench = Bench()
        let started = bench.dictation.start()
        #expect(bench.dictation.isRecording)
        bench.dictation.stop()
        await started?.value
        #expect(bench.model.phase == .idle && !bench.microphone.isOpen)
        #expect(bench.inserter.inserted.count == 1)
    }

    @Test func nothingStartsWithoutTheMicrophone() async {
        let bench = Bench(ready: false)
        await bench.dictation.start()?.value
        #expect(bench.model.phase == .failed("Allow the microphone first"))
        #expect(bench.microphone.starts == 0)
    }

    @Test func releasingWhileTheMicrophoneOpensStillFinishes() async throws {
        let bench = Bench()
        bench.microphone.opening = .milliseconds(60)
        let started = bench.dictation.start()
        try await Task.sleep(for: .milliseconds(20))
        await bench.dictation.stop()?.value
        await started?.value
        #expect(bench.model.phase == .idle)
        #expect(bench.inserter.inserted.count == 1)
    }

    @Test func cancelWhileTheMicrophoneOpensClosesIt() async throws {
        let bench = Bench()
        bench.microphone.opening = .milliseconds(60)
        let started = bench.dictation.start()
        try await Task.sleep(for: .milliseconds(20))
        await bench.dictation.cancel()?.value
        await started?.value
        #expect(bench.model.phase == .idle)
        #expect(!bench.microphone.isOpen)
        #expect(bench.inserter.inserted.isEmpty && bench.store.records.isEmpty)
    }

    @Test func aNewRecordingSurvivesTheOneCancelledBeforeIt() async throws {
        let bench = Bench()
        bench.microphone.opening = .milliseconds(60)
        let first = bench.dictation.start()
        try await Task.sleep(for: .milliseconds(20))
        let cancelled = bench.dictation.cancel()
        try await Task.sleep(for: .milliseconds(5))
        await bench.dictation.start()?.value
        _ = await (first?.value, cancelled?.value)
        #expect(bench.model.phase == .listening)
        #expect(bench.microphone.isOpen)
        await bench.dictation.stop()?.value
        #expect(bench.inserter.inserted == ["Hello There"])
        #expect(bench.microphone.starts == 2 && !bench.microphone.isOpen)
    }

    @Test func aSlowMicrophoneDoesNotHoldUpTheRecordingAfterACancel() async throws {
        let bench = Bench()
        bench.microphone.opening = .seconds(3)
        bench.dictation.start()
        try await Task.sleep(for: .milliseconds(20))
        bench.dictation.cancel()
        bench.microphone.opening = .zero
        let began = ContinuousClock.now
        await bench.dictation.start()?.value
        #expect(bench.model.phase == .listening && bench.microphone.isOpen)
        #expect(ContinuousClock.now - began < .seconds(1.5))
    }

    @Test func cancelThrowsTheWordsAway() async {
        let bench = Bench()
        await bench.dictation.start()?.value
        await bench.dictation.cancel()?.value
        #expect(bench.model.phase == .idle)
        #expect(bench.speech.cancelled == [1])
        #expect(bench.inserter.inserted.isEmpty && bench.store.records.isEmpty)
    }

    @Test func aSlipOfTheFingerDoesNothing() async {
        let bench = Bench()
        bench.microphone.samples = Array(repeating: 0, count: 1_000)
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.model.phase == .idle)
        #expect(bench.inserter.inserted.isEmpty && bench.store.records.isEmpty)
    }

    @Test func silenceSaysSo() async {
        let bench = Bench()
        bench.speech.text = "  "
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.model.notice == "No words heard")
        #expect(bench.inserter.inserted.isEmpty)
    }

    @Test func wordsAreSavedWhenTheAppRefusesThem() async {
        let bench = Bench()
        bench.inserter.outcome = .copied(reason: "Copied")
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.model.notice == "Copied")
        #expect(bench.store.records.count == 1)
    }

    @Test func dictatingInsideTalkspunDoesNotPaste() async {
        let bench = Bench()
        bench.inserter.destination = Destination(appName: "Talkspun", bundleID: "own.app")
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.inserter.inserted.isEmpty)
        #expect(bench.model.latest?.text == "Hello There")
    }

    @Test func historyCanBeOff() async {
        let bench = Bench()
        bench.model.preferences.keepHistory = false
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.store.records.isEmpty)
        #expect(bench.inserter.inserted.count == 1)
    }

    @Test func failuresRecover() async {
        let bench = Bench()
        bench.microphone.error = Broken()
        await bench.dictation.start()?.value
        #expect(bench.model.phase == .failed("It broke"))
        bench.microphone.error = nil
        bench.speech.error = Broken()
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.model.phase == .failed("It broke"))
        bench.speech.error = nil
        await bench.dictation.start()?.value
        await bench.dictation.stop()?.value
        #expect(bench.model.phase == .idle)
        #expect(bench.inserter.inserted.count == 1)
    }

    @Test func aLostMicrophoneKeepsWhatWasSaid() async throws {
        let bench = Bench()
        await bench.dictation.start()?.value
        bench.microphone.failure?("The microphone was unplugged")
        // A busy machine can need a while.
        let end = ContinuousClock.now + .seconds(10)
        while bench.model.phase != .idle || bench.inserter.inserted.isEmpty, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(bench.model.phase == .idle)
        #expect(bench.model.notice == "The microphone was unplugged")
        #expect(bench.inserter.inserted == ["Hello There"])
    }

    @Test(arguments: [false, true]) func aPressWhileFinishingStartsTheNextRecording(_ isReleasedEarly: Bool) async throws {
        let bench = Bench()
        bench.speech.decoding = .milliseconds(60)
        await bench.dictation.start()?.value
        let stopped = bench.dictation.stop()
        try await Task.sleep(for: .milliseconds(20))
        bench.dictation.start()
        #expect(bench.dictation.isRecording && bench.microphone.starts == 1)
        if isReleasedEarly { bench.dictation.stop() }
        await stopped?.value
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.inserter.inserted.count == 1 && bench.store.records.count == 1)
        #expect(bench.model.phase == (isReleasedEarly ? .idle : .listening))
        #expect(bench.microphone.starts == (isReleasedEarly ? 1 : 2))
    }

    /// The clipboard needs up to two seconds before the next text can use it. Nobody has to wait for that to talk.
    @Test func aNewRecordingStartsWhileTheLastTextIsDelivered() async throws {
        let bench = Bench()
        bench.inserter.pasting = .milliseconds(150)
        bench.inserter.outcome = .copied(reason: "Copied")
        await bench.dictation.start()?.value
        let first = bench.dictation.stop()
        #expect(await bench.inserterHas(1))
        bench.inserter.outcome = .inserted
        await bench.dictation.start()?.value
        #expect(bench.model.phase == .listening)
        await first?.value
        #expect(bench.model.phase == .listening && bench.microphone.isOpen, "the first text must not end the second recording")
        #expect(bench.model.notice == "The text before this one: Copied")
        await bench.dictation.stop()?.value
        #expect(bench.model.phase == .idle)
        #expect(bench.inserter.inserted.count == 2 && bench.store.records.count == 2)
    }
}
