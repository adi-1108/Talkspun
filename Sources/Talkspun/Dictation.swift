// One dictation from key press to delivered text. Talks only to the contracts in TalkspunModel,
// so the whole flow runs in tests with stand-ins for the microphone, the models and the other apps.
import Foundation
import TalkspunModel
import TalkspunUI

final class Dictation {
    struct Parts {
        var audio: any AudioCapturing
        var speech: any SpeechRecognizing
        var finisher: any TextFinishing
        var inserter: any TextInserting
        var store: any TranscriptStoring
    }

    enum Cue { case start, stop, cancel }

    /// Shorter than this is a slip of the finger, not speech.
    static let shortestSpeech = 4_000
    /// The draft only shows the last words, so older audio is not decoded again for it.
    static let draftWindow = 12 * 16_000
    /// A forgotten recording ends here and is still transcribed.
    static let longestSpeech = Duration.seconds(60 * 60)

    private let model: AppModel
    private let parts: Parts
    private let ownBundleID: String?
    private let cue: (Cue) -> Void
    private let recordChanged: () -> Void

    private var run = 0
    private var stopRequested = false
    /// The shortcut was pressed while the words before it were still being written down.
    private var startsAgain = false
    /// The text is ready and saved, and waits for the other app. A new recording can start meanwhile.
    private var isDelivering = false
    private var destination: Task<Destination, Never>?
    private var drafts: Task<Void, Never>?
    private var limit: Task<Void, Never>?
    private var opening: Task<SampleBuffer, any Error>?
    /// A cancelled recording may still be opening or closing the microphone. The next one waits for it.
    private var closing: Task<Void, Never>?

    /// From an accepted press until the recording ends.
    var isRecording: Bool { self.model.phase == .starting || self.model.phase == .listening || self.startsAgain }

    init(model: AppModel, parts: Parts, ownBundleID: String?, cue: @escaping (Cue) -> Void = { _ in },
         recordChanged: @escaping () -> Void = {}) {
        self.model = model
        self.parts = parts
        self.ownBundleID = ownBundleID
        self.cue = cue
        self.recordChanged = recordChanged
    }

    // `start`, `stop` and `cancel` change the phase before they return, so a key that is released at once is never missed.
    // What takes longer happens in the task they return. Tests wait for it.

    func toggle() {
        if self.isRecording { self.stop() } else { self.start() }
    }

    @discardableResult
    func start() -> Task<Void, Never>? {
        if self.model.phase == .finishing, !self.isDelivering {
            self.startsAgain = true
            return nil
        }
        guard !self.isRecording else { return nil }
        guard self.model.canDictate else {
            self.model.phase = .failed(self.model.microphone == .granted
                ? "Download a language first" : "Allow the microphone first")
            return nil
        }
        self.run += 1
        self.stopRequested = false
        self.isDelivering = false
        self.model.draft = ""
        self.model.notice = nil
        self.model.levels = Array(repeating: 0, count: self.model.levels.count)
        self.model.phase = .starting

        // The destination is read now, because the user may click elsewhere while talking.
        let inserter = self.parts.inserter
        self.destination = Task { await inserter.currentDestination() }
        self.parts.speech.warmUp()
        self.parts.finisher.warmUp()
        let run = self.run
        return Task { await self.open(run) }
    }

    private func open(_ run: Int) async {
        await self.closing?.value
        // Cancelled while waiting: the microphone was never opened for this run.
        guard run == self.run else { return }
        let audio = self.parts.audio
        let microphoneID = self.model.preferences.microphoneID
        let opening = Task { [weak self] in
            try await audio.start(
                microphoneID: microphoneID,
                level: { level in Task { @MainActor in self?.show(level, run: run) } },
                failure: { reason in Task { @MainActor in await self?.microphoneLost(reason, run: run) } }
            )
        }
        self.opening = opening
        let buffer: SampleBuffer
        do {
            buffer = try await opening.value
        } catch {
            guard run == self.run else { return }
            self.model.phase = .failed(error.localizedDescription)
            return
        }
        // `cancel` closes what it interrupted.
        guard run == self.run, self.model.phase == .starting else { return }
        self.opening = nil
        self.parts.speech.begin(utterance: run, buffer: buffer)
        self.model.phase = .listening
        self.model.listeningSince = .now
        self.cue(.start)
        self.drafts = self.makeDrafts(from: buffer, run: run)
        self.limit = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.longestSpeech)) != nil else { return }
            self?.stop()
        }
        // The key was released while the microphone was still opening.
        if self.stopRequested { await self.stop()?.value }
    }

    @discardableResult
    func stop() -> Task<Void, Never>? {
        self.startsAgain = false
        if self.model.phase == .starting { self.stopRequested = true }
        guard self.model.phase == .listening else { return nil }
        self.model.phase = .finishing
        self.endTimers()
        let run = self.run, stopped = ContinuousClock.now
        return Task { await self.finish(run, stopped) }
    }

    private func finish(_ run: Int, _ stopped: ContinuousClock.Instant) async {
        let place = self.destination
        guard let record = await self.record(run, stopped) else { return self.startIfAsked() }
        let destination = await place?.value ?? Destination()
        // Saved before delivery, so the words survive if the other app misbehaves.
        self.keep(record)
        self.model.latest = record
        self.isDelivering = true
        self.startIfAsked()

        var outcome = InsertOutcome.inserted
        if destination.bundleID != self.ownBundleID { outcome = await self.parts.inserter.insert(record.text, into: destination) }
        guard run == self.run else {
            if case let .copied(reason) = outcome { self.model.notice = "The text before this one: \(reason)" }
            return
        }
        if case let .copied(reason) = outcome { self.model.notice = reason }
        self.isDelivering = false
        self.model.draft = ""
        self.model.phase = .idle
    }

    /// The finished words, or nil with the phase already set when there are none.
    private func record(_ run: Int, _ stopped: ContinuousClock.Instant) async -> TranscriptRecord? {
        let samples = await self.parts.audio.stop()
        self.cue(.stop)
        guard samples.count >= Self.shortestSpeech else {
            self.parts.speech.cancel(utterance: run)
            self.model.phase = .idle
            return nil
        }
        let heard: RecognizedSpeech
        do {
            heard = try await self.parts.speech.finish(utterance: run, samples: samples)
        } catch {
            self.model.phase = .failed(error.localizedDescription)
            return nil
        }
        let destination = await self.destination?.value ?? Destination()
        let text = self.parts.finisher.finish(heard.text, language: heard.language, destination: destination,
                                              vocabulary: self.model.vocabulary, preferences: self.model.preferences)
        // "Literal new line" on its own is a real answer, although nothing in it can be seen.
        guard heard.text.contains(where: { !$0.isWhitespace }), !text.isEmpty else {
            self.model.phase = .idle
            self.model.notice = "No words heard"
            return nil
        }
        return TranscriptRecord(
            text: text, heard: heard.text, place: destination.appName, bundleID: destination.bundleID,
            language: heard.language, audioSeconds: Double(samples.count) / 16_000,
            latencyMilliseconds: (ContinuousClock.now - stopped).milliseconds
        )
    }

    private func startIfAsked() {
        guard self.startsAgain else { return }
        self.startsAgain = false
        self.start()
    }

    @discardableResult
    func cancel() -> Task<Void, Never>? {
        self.startsAgain = false
        guard self.isRecording else { return nil }
        let old = self.run
        let opening = self.opening
        let opened = self.model.phase == .listening
        self.opening = nil
        self.run += 1
        self.endTimers()
        self.parts.speech.cancel(utterance: old)
        self.model.draft = ""
        self.model.phase = .idle
        self.cue(.cancel)
        guard opened || opening != nil else { return nil }
        let audio = self.parts.audio
        let closing = Task {
            // Ends an opening that takes long, so the next recording does not have to wait for it.
            _ = await audio.stop()
            // It may have finished opening just now.
            if let opening, (try? await opening.value) != nil { _ = await audio.stop() }
        }
        self.closing = closing
        return closing
    }

    private func keep(_ record: TranscriptRecord) {
        guard self.model.preferences.keepHistory else { return }
        do {
            try self.parts.store.add(record)
            self.recordChanged()
        } catch {
            self.model.notice = "This transcript could not be saved"
        }
    }

    private func microphoneLost(_ reason: String, run: Int) async {
        guard run == self.run, self.model.phase == .listening else { return }
        // What was said so far is worth keeping.
        await self.stop()?.value
        if self.model.notice == nil { self.model.notice = reason }
    }

    private func show(_ level: Float, run: Int) {
        guard run == self.run, self.model.phase == .listening else { return }
        self.model.levels.removeFirst()
        self.model.levels.append(min(1, max(0, level)))
    }

    private func makeDrafts(from buffer: SampleBuffer, run: Int) -> Task<Void, Never> {
        let speech = self.parts.speech
        return Task { [weak self] in
            var seen = 0
            while !Task.isCancelled {
                let count = buffer.count
                let began = ContinuousClock.now
                if count - seen >= 4_800 {
                    seen = count
                    let length = min(count, Self.draftWindow)
                    let draft = await speech.preview(buffer.range(from: count - length, count: length))
                    guard let self, run == self.run, self.model.phase == .listening else { return }
                    if let draft, !draft.isEmpty { self.model.draft = draft }
                }
                // Leave the processor three quarters free, however slow the Mac is.
                let pause = max(.milliseconds(300), (ContinuousClock.now - began) * 3)
                guard (try? await Task.sleep(for: pause)) != nil else { return }
            }
        }
    }

    private func endTimers() {
        self.drafts?.cancel()
        self.limit?.cancel()
        self.drafts = nil
        self.limit = nil
        self.model.listeningSince = nil
    }
}

extension Duration {
    var milliseconds: Double {
        Double(self.components.seconds) * 1_000 + Double(self.components.attoseconds) / 1e15
    }
}
