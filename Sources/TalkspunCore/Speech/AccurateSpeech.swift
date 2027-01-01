// TinyASR, with Apple's transcriber for the final English text when the user asks for it. TinyASR still hears every
// recording: it shows the draft, tells the language, and its words are delivered whenever Apple has none.
import Foundation
import TalkspunModel

public final class AccurateSpeech: SpeechRecognizing, @unchecked Sendable {
    private let tiny: any LanguageHearing
    private let english: (any EnglishListening)?
    private let patience: Duration

    /// With fewer words in a whole file, TinyASR has to hear some too. See `finish`.
    private static let certain = 30

    private let lock = NSLock()
    private var isOn = false
    private var live: (utterance: Int, recording: any EnglishRecording)?

    public convenience init(_ tiny: TinySpeech) { self.init(tiny, english: AppleSpeech.listener()) }

    /// `patience` is how long Apple may take after TinyASR has its text.
    init(_ tiny: any LanguageHearing, english: (any EnglishListening)?, patience: Duration = .milliseconds(1_500)) {
        self.tiny = tiny
        self.english = english
        self.patience = patience
    }

    /// Turn this on only while Apple's model is on the Mac.
    public var isAccurate: Bool {
        get { self.lock.withLock { self.isOn } }
        set { self.lock.withLock { self.isOn = newValue } }
    }

    /// Nil when TinyASR works alone.
    private var helper: (any EnglishListening)? { self.isAccurate && self.tiny.canHearEnglish ? self.english : nil }

    public func prepare(packs: [String], muted: Set<String>) async throws { try await self.tiny.prepare(packs: packs, muted: muted) }
    public func listen(for words: [String]) { self.tiny.listen(for: words) }
    public func warmUp() { self.tiny.warmUp() }
    public func preview(_ samples: [Float]) async -> String? { await self.tiny.preview(samples) }

    public func begin(utterance: Int, buffer: SampleBuffer) {
        self.tiny.begin(utterance: utterance, buffer: buffer)
        let new = self.helper.map { (utterance: utterance, recording: $0.listen(to: buffer)) }
        let old = self.lock.withLock {
            defer { self.live = new }
            return self.live
        }
        old?.recording.cancel()
    }

    public func cancel(utterance: Int) {
        self.tiny.cancel(utterance: utterance)
        self.take(utterance)?.cancel()
    }

    public func finish(utterance: Int, samples: [Float]) async throws -> RecognizedSpeech {
        guard let recording = self.take(utterance) ?? self.helper?.listen(to: SampleBuffer()) else { return try await self.tiny.finish(utterance: utterance, samples: samples) }
        defer { recording.cancel() }
        // Both at once. Whether Apple's answer counts is known when the language is.
        let answer = Answer { try await recording.finish(samples) }
        let heard = try await self.tiny.finish(utterance: utterance, samples: samples)
        // Apple makes up a word or two for a fan or an empty room. TinyASR hears nothing there.
        guard heard.language == "en", heard.text.hasWords, let text = await answer.text(within: self.patience) else { return heard }
        return RecognizedSpeech(text: text, language: "en")
    }

    public func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> RecognizedSpeech {
        if let helper, try await self.tiny.language(of: samples) == "en",
           let text = try? await helper.transcribe(samples, progress: progress), text.hasWords {
            let apple = RecognizedSpeech(text: text, language: "en")
            if text.split(whereSeparator: \.isWhitespace).count >= Self.certain { return apple }
            let heard = try await self.tiny.transcribe(samples, progress: nil)
            return heard.text.hasWords ? apple : heard
        }
        try Task.checkCancellation()
        return try await self.tiny.transcribe(samples, progress: progress)
    }

    private func take(_ utterance: Int) -> (any EnglishRecording)? {
        self.lock.withLock {
            guard let live, live.utterance == utterance else { return nil }
            self.live = nil
            return live.recording
        }
    }
}

/// What `AccurateSpeech` needs to know besides the text.
protocol LanguageHearing: SpeechRecognizing {
    var canHearEnglish: Bool { get }
    func language(of samples: [Float]) async throws -> String
}

private extension String {
    var hasWords: Bool { self.contains { $0.isLetter || $0.isNumber } }
}

/// An answer that may come late or never. A task group would wait for it even after giving up.
private final class Answer: @unchecked Sendable {
    private let lock = NSLock()
    private var isDone = false
    private var found: String?
    private var waiting: CheckedContinuation<String?, Never>?

    init(_ body: @escaping @Sendable () async throws -> String) {
        Task.detached(priority: .userInitiated) { self.settle(try? await body()) }
    }

    /// Nil when there are no words in it, or when time is up.
    func text(within patience: Duration) async -> String? {
        let clock = Task.detached(priority: .userInitiated) {
            if (try? await Task.sleep(for: patience)) != nil { self.settle(nil) }
        }
        defer { clock.cancel() }
        return await withCheckedContinuation { waiting in
            let isDone = self.lock.withLock {
                if !self.isDone { self.waiting = waiting }
                return self.isDone
            }
            if isDone { waiting.resume(returning: self.found) }
        }
    }

    /// Only the first one counts.
    private func settle(_ text: String?) {
        let waiting = self.lock.withLock {
            guard !self.isDone else { return nil as CheckedContinuation<String?, Never>? }
            self.isDone = true
            self.found = text.flatMap { $0.hasWords ? $0 : nil }
            defer { self.waiting = nil }
            return self.waiting
        }
        waiting?.resume(returning: self.lock.withLock { self.found })
    }
}
