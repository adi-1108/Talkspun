// One dictation from key press to delivered text. Talks only to the contracts in LiltpadModel,
// so the whole flow runs in tests with stand-ins for the microphone, the models and the other apps.
import Foundation
import LiltpadModel
import LiltpadUI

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
    private var destination: Task<Destination, Never>?
    private var drafts: Task<Void, Never>?
    private var limit: Task<Void, Never>?
    private var opening: Task<SampleBuffer, any Error>?
    /// A cancelled recording may still be opening or closing the microphone. The next one waits for it.
    private var closing: Task<Void, Never>?

    init(model: AppModel, parts: Parts, ownBundleID: String?, cue: @escaping (Cue) -> Void = { _ in },
         recordChanged: @escaping () -> Void = {}) {
        self.model = model
        self.parts = parts
        self.ownBundleID = ownBundleID
        self.cue = cue
        self.recordChanged = recordChanged
    }

    func toggle() {
        switch self.model.phase {
        case .idle, .failed: Task { await self.start() }
        case .starting, .listening: Task { await self.stop() }
        case .finishing: break
        }
    }

    func start() async {
        guard !self.model.phase.isActive else { return }
        guard self.model.canDictate else {
            self.model.phase = .failed(self.model.microphone == .granted
                ? "Download a language first" : "Allow the microphone first")
            return
        }
        self.run += 1
        let run = self.run
        self.stopRequested = false
        self.model.draft = ""
        self.model.notice = nil
        self.model.levels = Array(repeating: 0, count: self.model.levels.count)
        self.model.phase = .starting

        // The destination is read now, because the user may click elsewhere while talking.
        let inserter = self.parts.inserter
        self.destination = Task { await inserter.currentDestination() }
        self.parts.speech.warmUp()
        self.parts.finisher.warmUp()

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
            await self?.stop()
        }
        // The key was released while the microphone was still opening.
        if self.stopRequested { await self.stop() }
    }

    func stop() async {
        if self.model.phase == .starting {
            self.stopRequested = true
            return
        }
        guard self.model.phase == .listening else { return }
        let run = self.run
        let stopped = ContinuousClock.now
        self.model.phase = .finishing
        self.endTimers()
        let samples = await self.parts.audio.stop()
        self.cue(.stop)
        guard run == self.run else { return }
        guard samples.count >= Self.shortestSpeech else {
            self.parts.speech.cancel(utterance: run)
            self.model.phase = .idle
            return
        }

        let heard: RecognizedSpeech
        do {
            heard = try await self.parts.speech.finish(utterance: run, samples: samples)
        } catch {
            guard run == self.run else { return }
            self.model.phase = .failed(error.localizedDescription)
            return
        }
        guard run == self.run else { return }
        let destination = await self.destination?.value ?? Destination()
        let text = self.parts.finisher.finish(heard.text, destination: destination,
                                              vocabulary: self.model.vocabulary, preferences: self.model.preferences)
        guard run == self.run else { return }
        // "Literal new line" on its own is a real answer, although nothing in it can be seen.
        guard heard.text.contains(where: { !$0.isWhitespace }), !text.isEmpty else {
            self.model.phase = .idle
            self.model.notice = "No words heard"
            return
        }
        let record = TranscriptRecord(
            text: text, heard: heard.text, place: destination.appName, bundleID: destination.bundleID,
            language: heard.language, audioSeconds: Double(samples.count) / 16_000,
            latencyMilliseconds: (ContinuousClock.now - stopped).milliseconds
        )
        // Saved before delivery, so the words survive if the other app misbehaves.
        self.keep(record)
        if destination.bundleID != self.ownBundleID,
           case let .copied(reason) = await self.parts.inserter.insert(text, into: destination),
           run == self.run {
            self.model.notice = reason
        }
        guard run == self.run else { return }
        self.model.latest = record
        self.model.draft = ""
        self.model.phase = .idle
    }

    func cancel() async {
        guard self.model.phase == .starting || self.model.phase == .listening else { return }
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
        guard opened || opening != nil else { return }
        let audio = self.parts.audio
        let closing = Task {
            // Nothing to close when opening failed.
            if let opening, (try? await opening.value) == nil { return }
            _ = await audio.stop()
        }
        self.closing = closing
        await closing.value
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
        await self.stop()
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
