// Speech to text with TinyASR: picks the language pack, decodes finished sentences while the user still talks, and
// keeps the weights in memory only while they are needed.
// Adapted from FluidVoice (GPLv3), TinyASRProvider.swift.
import Foundation
import TalkspunModel

public final class TinySpeech: LanguageHearing, @unchecked Sendable {
    /// One recording that is decoded ahead of time. TinyASR finishes a sentence at each longer pause, so only the last
    /// one is left when the recording stops.
    private final class WorkAhead: @unchecked Sendable {
        let utterance: Int
        let buffer: SampleBuffer
        /// Guarded by `stateLock`.
        var isRecording = true
        /// Guarded by `engineLock`.
        var pass: SpeechPass?
        /// Guarded by `engineLock`. The text up to the last pause.
        var ready: ReadyAnswer?
        /// Guarded by `engineLock`. Where the last pause was that has been looked at, so no pause is heard twice.
        var paused = 0

        init(utterance: Int, buffer: SampleBuffer) {
            self.utterance = utterance
            self.buffer = buffer
        }
    }

    /// The language heard in an utterance that is still growing. The utterance is recognized by its first second.
    private struct Route {
        var start: [Float]
        var voice: Voice
        /// How much audio that is based on. After twice as much it is time to listen again.
        var heard: Int
    }

    private enum Purpose {
        case preview(epoch: Int)
        case final(WorkAhead?)
        case file(progress: (@Sendable (Double) -> Void)?)

        var isPreview: Bool { if case .preview = self { true } else { false } }
    }

    private let files: PackFolder
    private let idleSeconds: Double

    /// One decode at a time. Guards the models, `route` and the passes of work ahead.
    private let engineLock = NSLock()
    private var weights: PackWeights?
    private var languageCheck: LanguageCheck?
    private var route: Route?
    /// The best guess for the next recording.
    private var lastVoice: Voice?
    private var release: Task<Void, Never>?
    /// Seconds of audio that `finish` did not have to decode again. For tests.
    private(set) var reusedChunks = 0
    /// Recordings whose text was ready before they ended. For tests.
    private(set) var readyAnswers = 0

    /// Held only for a moment, never during a decode.
    private let stateLock = NSLock()
    private var choice: Repertoire?
    /// The number of the last `prepare`. An older one that is still waiting has nothing to say any more.
    private var prepared = 0
    private var hints = ""
    private var live: WorkAhead?
    private var finishing = 0
    /// Goes up when a recording ends. Previews started before that give up.
    private var epoch = 0

    /// `models` is the folder that `PackStore` fills.
    public init(models: URL, idleSeconds: Double = 20) {
        self.files = PackFolder(root: models)
        self.idleSeconds = idleSeconds
    }

    deinit { self.release?.cancel() }

    // MARK: - Loading

    public func prepare(packs wanted: [String], muted: Set<String> = []) async throws {
        var seen = Set<String>()
        let packs = wanted.filter { self.files.hasPack($0) && seen.insert($0).inserted }
        let number = self.stateLock.withLock {
            self.prepared += 1
            return self.prepared
        }
        guard let choice = Repertoire(packs: packs, muted: muted) else { throw SpeechError.noPack }
        try await self.run {
            self.engineLock.lock()
            defer { self.engineLock.unlock() }
            let (isLast, current) = self.stateLock.withLock { (number == self.prepared, self.choice) }
            guard isLast, choice != current else { return }
            self.releaseModels()
            // Checks the file now, not at the first dictation.
            try self.load(choice.usual.pack)
            self.lastVoice = nil
            self.stateLock.withLock { self.choice = choice }
            self.releaseWhenIdle()
        }
    }

    public func listen(for words: [String]) {
        let hints = Self.hints(for: words).joined(separator: ", ")
        self.stateLock.withLock { self.hints = hints }
    }

    /// Newest first. A long expansion takes a slot away from a name the user actually says.
    static func hints(for words: [String]) -> [String] {
        var seen = Set<String>()
        var hints: [String] = []
        for word in words where word.count <= 40 && word.contains(where: \.isLetter) && !word.contains(where: \.isNewline) {
            guard !word.contains(","), word.split(whereSeparator: \.isWhitespace).count <= 3, seen.insert(word.lowercased()).inserted else { continue }
            hints.append(word)
            if hints.count == 32 { break }
        }
        return hints
    }

    public func warmUp() {
        Task.detached(executorPreference: WaitingRoom.dictation, priority: .userInitiated) { [weak self] in self?.loadModels() }
    }

    private func loadModels() {
        self.engineLock.lock()
        defer { self.engineLock.unlock() }
        guard let choice = self.stateLock.withLock({ self.choice }) else { return }
        // An error shows up again at the first decode.
        _ = try? self.load(self.guess(choice).pack)
        if choice.needsCheck { self.loadLanguageCheck() }
        self.releaseWhenIdle()
    }

    /// Needs `engineLock`.
    private func releaseModels() {
        self.stateLock.withLock { self.live }?.pass = nil
        self.weights = nil
        self.languageCheck = nil
        self.route = nil
    }

    /// False once the weights were released. For tests.
    var isLoaded: Bool { self.engineLock.withLock { self.weights != nil || self.languageCheck != nil } }

    /// Needs `engineLock`.
    @discardableResult
    private func load(_ pack: String) throws -> PackWeights {
        if let weights, weights.pack == pack { return weights }
        self.weights = nil // Two packs are never needed at once.
        let loaded = try PackWeights(pack: pack, files: self.files)
        self.weights = loaded
        return loaded
    }

    private func loadLanguageCheck() {
        if self.languageCheck == nil { self.languageCheck = LanguageCheck(files: self.files) }
    }

    /// Needs `engineLock`. Starts the idle time over.
    private func releaseWhenIdle() {
        self.release?.cancel()
        self.release = Task.detached(executorPreference: WaitingRoom.dictation, priority: .utility) { [weak self, idleSeconds] in
            do { try await Task.sleep(for: .seconds(idleSeconds)) } catch { return }
            self?.engineLock.withLock {
                guard !Task.isCancelled else { return }
                self?.releaseModels()
                // Freed scratch buffers stay in empty malloc regions. Give those pages back once per idle spell.
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    // MARK: - Dictation

    /// Always follow with `finish` or `cancel`.
    public func begin(utterance: Int, buffer: SampleBuffer) {
        let work = WorkAhead(utterance: utterance, buffer: buffer)
        self.stateLock.withLock {
            self.live?.isRecording = false
            self.live = work
        }
        Task.detached(executorPreference: WaitingRoom.dictation, priority: .userInitiated) { [weak self] in
            while let pause = self?.workAhead(work) {
                do { try await Task.sleep(for: .milliseconds(pause)) } catch { return }
            }
        }
    }

    public func preview(_ samples: [Float]) async -> String? {
        guard samples.count >= 1600 else { return nil }
        let epoch = self.stateLock.withLock { self.epoch }
        return try? await self.run { try self.decode(samples, for: .preview(epoch: epoch)) }.text
    }

    public func finish(utterance: Int, samples: [Float]) async throws -> RecognizedSpeech {
        let work = self.stateLock.withLock {
            self.epoch += 1
            self.finishing += 1
            return self.endRecording(utterance)
        }
        defer { self.stateLock.withLock { self.finishing -= 1 } }
        return try await self.run { try self.decode(Self.padded(samples), for: .final(work)) }
    }

    public func cancel(utterance: Int) {
        self.stateLock.withLock {
            if self.endRecording(utterance) != nil { self.epoch += 1 }
        }
    }

    /// Needs `stateLock`.
    private func endRecording(_ utterance: Int) -> WorkAhead? {
        guard let work = self.live, work.utterance == utterance else { return nil }
        work.isRecording = false
        self.live = nil
        return work
    }

    public func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)? = nil) async throws -> RecognizedSpeech {
        try await self.run(in: .files) { try self.decode(Self.padded(samples), for: .file(progress: progress)) }
    }

    /// False when the user speaks no English, or no pack that knows it is installed.
    var canHearEnglish: Bool { self.stateLock.withLock { self.choice?.languages.contains("en") ?? false } }

    /// What is spoken in a file, without writing it down.
    func language(of samples: [Float]) async throws -> String {
        try await self.run(in: .files) {
            self.engineLock.lock()
            defer {
                self.releaseWhenIdle()
                self.engineLock.unlock()
            }
            guard let choice = self.stateLock.withLock({ self.choice }) else { throw SpeechError.noPack }
            return PackCatalog.base(of: self.voice(in: samples, among: choice).language)
        }
    }

    /// Short words like "yes" or "stop" are only heard with a second of audio around them.
    private static func padded(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty, samples.count < 16_000 else { return samples }
        return samples + [Float](repeating: 0, count: 16_000 - samples.count)
    }

    /// Off the caller's thread, and cancelled with it.
    private func run<Value: Sendable>(in room: WaitingRoom = .dictation, _ body: @escaping @Sendable () throws -> Value) async throws -> Value {
        let task = Task.detached(executorPreference: room, priority: .userInitiated, operation: body)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    // MARK: - Decoding

    private func decode(_ samples: [Float], for purpose: Purpose) throws -> RecognizedSpeech {
        guard !samples.isEmpty else { return RecognizedSpeech(text: "") }
        self.engineLock.lock()
        defer {
            self.releaseWhenIdle()
            self.engineLock.unlock()
        }
        guard let choice = self.stateLock.withLock({ self.choice }) else { throw SpeechError.noPack }
        switch purpose {
        case .preview:
            // Work ahead has listened to the recording from its start. A long preview begins somewhere in the middle.
            let voice = self.stateLock.withLock { self.live }?.pass?.voice
                ?? self.voiceSoFar(count: samples.count, choice) { Array(samples.prefix($0)) }
            return try self.pass(over: samples, voice, for: purpose)
        case .file:
            return try self.pass(over: samples, self.voice(in: samples, among: choice), for: purpose)
        case let .final(work):
            let hints = self.stateLock.withLock { self.hints }
            if let ready = work?.ready, ready.answers(samples, hints: hints, choice: choice) {
                self.readyAnswers += 1
                return ready.speech
            }
            return try self.final(samples, work, choice)
        }
    }

    /// The full search in the language that is spoken. Gives up when `abandon` says so. Needs `engineLock`.
    private func final(_ samples: [Float], _ work: WorkAhead?, _ choice: Repertoire,
                       abandon: @escaping () -> Bool = { false }) throws -> RecognizedSpeech {
        let guess = work?.pass?.voice ?? self.guess(choice)
        guard choice.needsCheck else { return try self.pass(over: samples, guess, for: .final(work), abandon: abandon) }
        // The language check alone decides, exactly as if it ran first. It takes up to 40 ms, so decode in the
        // likely language meanwhile: usually it is the right one.
        // Load before sharing the immutable detector with the pass.
        self.loadLanguageCheck()
        let detector = self.languageCheck
        let check = CheckResult()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            check.finish(detector?.voice(in: samples, among: choice) ?? choice.usual)
        }
        let attempt = Result { try self.pass(over: samples, guess, for: .final(work)) { check.rulesOut(guess) || abandon() } }
        group.wait() // Also after an error: the check uses models this lock protects.
        let voice = check.voice ?? guess
        self.lastVoice = voice
        return try voice == guess ? attempt.get() : self.pass(over: samples, voice, for: .final(work), abandon: abandon)
    }

    /// Needs `engineLock`.
    private func guess(_ choice: Repertoire) -> Voice { self.lastVoice ?? choice.usual }

    /// Needs `engineLock`, or a caller that holds it and waits.
    private func voice(in samples: [Float], among choice: Repertoire) -> Voice {
        guard choice.needsCheck else { return choice.usual }
        self.loadLanguageCheck()
        return self.languageCheck?.voice(in: samples, among: choice) ?? choice.usual
    }

    /// The language of a recording that is still going on, for previews and work ahead. The first second often sounds
    /// like several languages, so it listens again after 2, 4, 8, 16 and 32 seconds. Needs `engineLock`.
    private func voiceSoFar(count: Int, _ choice: Repertoire, _ beginning: (Int) -> [Float]) -> Voice {
        guard choice.needsCheck, count >= 16_000 else { return self.guess(choice) }
        let start = beginning(16_000)
        if let route, route.start == start, count < 2 * route.heard || route.heard >= 32 * 16_000 { return route.voice }
        let voice = self.voice(in: beginning(min(count, 60 * 16_000)), among: choice)
        self.route = Route(start: start, voice: voice, heard: count)
        return voice
    }

    /// One pass in this language. Throws `CancellationError` when the result is not wanted any more. Needs `engineLock`.
    private func pass(over samples: [Float], _ voice: Voice, for purpose: Purpose,
                      abandon: () -> Bool = { false }) throws -> RecognizedSpeech {
        func unwanted() -> Bool {
            if case let .preview(epoch) = purpose, self.previewShouldYield(epoch) { return true }
            return Task.isCancelled || abandon()
        }
        if unwanted() { throw CancellationError() }
        let pass: SpeechPass
        let hints = self.stateLock.withLock { self.hints }
        if case let .final(work?) = purpose, let ahead = work.pass, ahead.voice == voice, ahead.hints == hints, ahead.isPrefix(of: samples) {
            pass = ahead
            work.pass = nil
            self.weights = ahead.weights
            if self.stateLock.withLock({ !work.isRecording }) { self.reusedChunks += pass.pushed / SpeechPass.chunk }
        } else {
            pass = try SpeechPass(voice, self.load(voice.pack), beam: purpose.isPreview ? 1 : 4, hints: hints)
        }
        while pass.advance(samples, unwanted: unwanted) {
            try Task.checkCancellation()
            if unwanted() { throw CancellationError() }
            if case let .file(progress) = purpose {
                progress?(Double(pass.pushed) / Double(samples.count))
                self.letDictationGoFirst()
            }
        }
        pass.finish(unwanted: unwanted)
        if unwanted() { throw CancellationError() }
        if !purpose.isPreview {
            try pass.recover(in: samples, speechDuration: {
                self.loadLanguageCheck()
                return self.languageCheck?.speechDuration(in: $0) ?? 0
            }, unwanted: unwanted) {
                if case .file = purpose { self.letDictationGoFirst() }
            }
        }
        if unwanted() { throw CancellationError() }
        return pass.result
    }

    private func previewShouldYield(_ epoch: Int) -> Bool {
        // The second case: it was asked for when the recording had stopped already.
        self.stateLock.withLock { epoch != self.epoch || (self.finishing > 0 && self.live == nil) }
    }

    /// A long file must not hold up someone who starts to talk. The pass keeps its own weights alive.
    private func letDictationGoFirst() {
        func isDictating() -> Bool { self.stateLock.withLock { self.live != nil || self.finishing > 0 } }
        guard isDictating() else { return }
        self.engineLock.unlock()
        while isDictating(), !Task.isCancelled { usleep(20_000) }
        self.engineLock.lock()
    }

    /// Decodes the next whole chunk of a recording, if there is one. Returns the milliseconds to wait before the next
    /// call, or nil when there is nothing left to do. Nothing done here is trusted: `finish` takes it over only when the
    /// pack and every sample are what it would have decoded itself.
    private func workAhead(_ work: WorkAhead) -> Int? {
        // Never queue behind a preview: this thread can do something else.
        guard self.engineLock.try() else { return 20 }
        defer { self.engineLock.unlock() }
        // Read with `engineLock` held: once the final pass has it, this never touches the pass again.
        let (isRecording, choice, hints) = self.stateLock.withLock { (work.isRecording, self.choice, self.hints) }
        guard isRecording else { return nil }
        guard let choice else { return 200 }
        // The text is ready and nobody has gone on talking. Starting over now would only be in the way.
        if let ready = work.ready {
            let from = ready.samples.count, count = work.buffer.count - from
            if ready.hints == hints, ready.choice == choice, count <= 0 || ready.pause.covers(work.buffer.range(from: from, count: count)[...]) { return 20 }
            work.ready = nil
        }
        let chunk = SpeechPass.chunk
        let available = work.buffer.count
        guard available >= (work.pass?.pushed ?? 0) + chunk else {
            self.answerAhead(work, choice, hints)
            return 20
        }

        let voice = self.voiceSoFar(count: available, choice) { work.buffer.range(from: 0, count: $0) }
        if work.pass?.voice != voice {
            // Another language than expected: starts over. On an error the final pass decodes from the start and reports it.
            work.pass = nil
            guard let pass = try? SpeechPass(voice, self.load(voice.pack), beam: 4, hints: hints) else { return nil }
            work.pass = pass
        }
        guard let pass = work.pass else { return nil }
        let start = pass.pushed
        let next = work.buffer.range(from: start, count: chunk)
        guard next.count == chunk else { return 5 }
        pass.advance(live: next)
        if pass.pushed >= 8 * chunk, pass.hasLiveGapReady() {
            // Only copy the audio buffer when a >= 1 s gap actually exists to inspect.
            let samples = work.buffer.all()
            if samples.count >= pass.pushed {
                try? pass.recover(in: samples, live: true, speechDuration: {
                    self.loadLanguageCheck()
                    return self.languageCheck?.speechDuration(in: $0) ?? 0
                }, unwanted: { self.stateLock.withLock { !work.isRecording } }) {}
            }
        }
        self.releaseWhenIdle()
        return work.buffer.count >= start + 2 * chunk ? 1 : 20
    }

    /// Writes down the whole recording at a pause, as if it ended there. Most recordings do end in one: the speaker
    /// finishes, then lets the key go. Takes the pass over, so only the last sentence is left to do. When the speaker
    /// goes on, the next calls decode the beginning again while there is time for it. Needs `engineLock`.
    private func answerAhead(_ work: WorkAhead, _ choice: Repertoire, _ hints: String) {
        let count = work.buffer.count
        guard count >= 8_000, count <= ReadyAnswer.longest, count >= work.paused + Pause.frame else { return }
        let samples = work.buffer.range(from: 0, count: count)
        guard let pause = Pause(in: samples), pause.ends(samples) else { return }
        // Still the same pause.
        if work.paused > 0, pause.covers(samples[min(work.paused, count)...]) { return }
        work.paused = count
        let speech = try? self.final(Self.padded(samples), work, choice) {
            let now = work.buffer.count
            return now > count && !pause.covers(work.buffer.range(from: count, count: now - count)[...])
        }
        work.ready = speech.map { ReadyAnswer(samples: samples, pause: pause, hints: hints, choice: choice, speech: $0) }
        self.releaseWhenIdle()
    }
}

/// The answer of a language check that runs beside a decode.
private final class CheckResult: @unchecked Sendable {
    private let lock = NSLock()
    private var found: Voice?

    var voice: Voice? { self.lock.withLock { self.found } }
    func finish(_ voice: Voice) { self.lock.withLock { self.found = voice } }
    func rulesOut(_ voice: Voice) -> Bool { self.voice.map { $0 != voice } ?? false }
}
