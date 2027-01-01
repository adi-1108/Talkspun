// Connects Core to the interface: fills AppModel, answers its actions and applies the preferences.
import AppKit
import TalkspunCore
import TalkspunModel
import TalkspunUI

final class Controller {
    let model = AppModel()

    private static let pageSize = 60

    private let permissions = Permissions()
    private let microphone = MicrophoneCapture()
    private let packs: PackStore
    private let speech: AccurateSpeech
    private let finisher = TextFinisher()
    private let transcripts: TranscriptStore
    private let vocabulary: VocabularyStore
    private let preferences: PreferencesStore
    private let shortcut = ShortcutMonitor()
    private let cues = Cues()
    private let inserter = TextInserter()
    private let dictation: Dictation

    private var gesture: ShortcutGesture
    private var applied: Preferences?
    private var awake: SleepGuard?
    private var search = 0
    private var isSearching = false
    private var installsAppleModel = false
    private var importing: Task<Void, Never>?
    private var preparing: Task<Void, Never>?

    init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let models = folder.appending(path: "Models")
        self.packs = PackStore(folder: models)
        self.speech = AccurateSpeech(TinySpeech(models: models))
        self.transcripts = try TranscriptStore(url: folder.appending(path: "Transcripts.sqlite"))
        self.vocabulary = VocabularyStore(url: folder.appending(path: "Vocabulary.json"))
        self.preferences = PreferencesStore(url: folder.appending(path: "Preferences.json"))
        self.model.preferences = self.preferences.load()
        self.gesture = ShortcutGesture(activation: self.model.preferences.activation)

        let model = self.model
        let cues = self.cues
        // Filled below: Swift allows no `self` before every property has a value.
        weak var controller: Controller?
        self.dictation = Dictation(
            model: model,
            parts: .init(audio: self.microphone, speech: self.speech, finisher: self.finisher,
                         inserter: self.inserter, store: self.transcripts),
            ownBundleID: Bundle.main.bundleIdentifier,
            cue: { cue in
                guard model.preferences.sounds else { return }
                cues.play(cue == .start ? .start : cue == .stop ? .stop : .cancel)
            },
            recordChanged: { controller?.reload() }
        )
        controller = self

        model.version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"
        model.vocabulary = self.vocabulary.load()
        model.packs = self.packs.catalog()
        // Before the first download, underline the languages the Mac is set up for.
        if !model.preferences.welcomed, model.preferences == Preferences(), let usual = model.packs.first(where: { model.preferences.packs.contains($0.id) }) {
            model.preferences.mutedLanguages = usual.unspoken(on: Locale.preferredLanguages)
        }
        if let damaged = self.transcripts.damagedFile {
            model.notice = "The transcript library was damaged. It was set aside as \(damaged.lastPathComponent), and a new one has started."
        }
        self.refreshSystem()
        self.connect()
        self.reload()
        self.shortcut.onBlockedChange = { [weak self] _ in self?.refreshSystem() }
        track { [weak self] in self?.apply(model.preferences) }
        track { [speech] in speech.listen(for: model.vocabulary.filter(\.isNameCandidate).map(\.written)) }
        track { [weak self] in self?.follow(model.phase) }
        track { [speech] in speech.isAccurate = model.preferences.accurate && model.appleModel == .ready }
        // Asked only when it matters, so people who leave it off never load Apple's framework for it.
        track { [weak self] in if model.page == .settings || model.preferences.accurate { self?.findAppleModel() } }
    }

    /// Permissions, microphones and the login item can change outside the app, so they are read again whenever it matters.
    func refreshSystem() {
        self.set(\.microphone, self.permissions.microphone)
        self.set(\.typing, self.permissions.typing)
        self.set(\.typingProblem, self.permissions.typingProblem ?? self.shortcut.blocked)
        self.set(\.microphones, self.microphone.microphones())
        let opensAtLogin = LoginItem.state == .on
        if self.model.preferences.launchAtLogin != opensAtLogin { self.model.preferences.launchAtLogin = opensAtLogin }
    }

    /// False when nothing of the user is still on loan, so the app can quit at once.
    var hasClipboard: Bool { self.inserter.hasClipboard }
    func returnClipboard() async { await self.inserter.returnClipboard() }

    // MARK: - Following the state

    private func follow(_ phase: Phase) {
        self.shortcut.capturesEscape = phase == .starting || phase == .listening
        if phase.isActive, self.awake == nil { self.awake = SleepGuard("Dictating") }
        if !phase.isActive { self.awake = nil }
    }

    private func apply(_ new: Preferences) {
        let old = self.applied
        guard new != old else { return }
        self.applied = new
        if old != nil {
            do { try self.preferences.save(new) } catch { self.model.notice = "The settings could not be saved" }
        }
        self.gesture.activation = new.activation
        if new.shortcut != old?.shortcut { self.listen() }
        if new.packs != old?.packs || new.mutedLanguages != old?.mutedLanguages { self.prepare() }
        if let old, new.accurate, !old.accurate { self.installAppleModel() }
        if let old, new.launchAtLogin != old.launchAtLogin {
            do { try LoginItem.set(new.launchAtLogin) } catch { self.model.notice = "macOS did not allow opening at login" }
        }
    }

    private func listen() {
        _ = self.shortcut.start(self.model.preferences.shortcut) { [weak self] event in self?.handle(event) }
    }

    private func handle(_ event: ShortcutEvent) {
        switch self.gesture.handle(event, at: self.shortcut.eventTime, recording: self.dictation.isRecording) {
        case .start: self.dictation.start()
        case .stop: self.dictation.stop()
        case .cancel: self.dictation.cancel()
        case nil: break
        }
    }

    private func prepare() {
        let wanted = self.model.preferences.packs, muted = self.model.preferences.mutedLanguages
        self.preparing?.cancel()
        self.preparing = Task { [weak self, speech] in
            // Fails only when no wanted pack is on disk, and then the views already ask for one.
            try? await speech.prepare(packs: wanted, muted: muted)
            guard !Task.isCancelled else { return }
            self?.preparing = nil
        }
    }

    // MARK: - Actions

    private func connect() {
        var actions = AppActions()
        actions.toggleDictation = { [weak self] in self?.dictation.toggle() }
        actions.cancelDictation = { [weak self] in _ = self?.dictation.cancel() }
        actions.requestMicrophone = { [weak self] in
            Task {
                _ = await self?.permissions.requestMicrophone()
                self?.refreshSystem()
            }
        }
        actions.requestTyping = { [weak self] in self?.permissions.requestTyping() }
        actions.openMicrophoneSettings = { [weak self] in self?.permissions.openMicrophoneSettings() }
        actions.setRecordingShortcut = { [weak self] recording in
            if recording { self?.shortcut.stop() } else { self?.listen() }
        }
        actions.search = { [weak self] query in
            self?.model.query = query
            self?.reload()
        }
        actions.loadMoreTranscripts = { [weak self] in self?.loadMore() }
        actions.copy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        actions.saveTranscript = { [weak self] record in
            guard let self else { return }
            try self.transcripts.add(record)
            if self.model.latest?.id == record.id { self.model.latest = record }
            self.reload()
        }
        actions.deleteTranscripts = { [weak self] ids in
            self?.change { try $0.delete(ids) }
            if let latest = self?.model.latest, ids.contains(latest.id) { self?.model.latest = nil }
        }
        actions.deleteAllTranscripts = { [weak self] in
            self?.change { try $0.deleteAll() }
            self?.model.latest = nil
        }
        actions.saveVocabulary = { [weak self] entry in
            guard let self else { return }
            var entries = self.model.vocabulary
            if let index = entries.firstIndex(where: { $0.id == entry.id }) { entries[index] = entry } else { entries.insert(entry, at: 0) }
            self.save(entries)
        }
        actions.deleteVocabulary = { [weak self] id in
            guard let self else { return }
            self.save(self.model.vocabulary.filter { $0.id != id })
        }
        actions.transcribeFiles = { [weak self] urls in self?.transcribe(urls) }
        actions.clearFiles = { [weak self] in self?.model.files.removeAll { if case .working = $0.state { false } else { true } } }
        actions.installPack = { [weak self] id in self?.install(id) }
        actions.removePack = { [weak self] id in self?.remove(id) }
        actions.installAppleModel = { [weak self] in self?.installAppleModel() }
        actions.openSource = { NSWorkspace.shared.open(Links.source) }
        self.model.actions = actions
    }

    private func save(_ entries: [VocabularyEntry]) {
        do { self.model.vocabulary = try self.vocabulary.save(entries) } catch { self.model.notice = error.localizedDescription }
    }

    private func change(_ edit: (TranscriptStore) throws -> Void) {
        do { try edit(self.transcripts) } catch { self.model.notice = "The transcripts could not be changed" }
        self.reload()
    }

    private func reload() {
        self.fetch(limit: max(Self.pageSize, min(self.model.transcripts.count, 600)), offset: 0)
    }

    private func loadMore() {
        // The page after a list that is about to change would be the wrong one. The new list asks again.
        guard self.model.hasMoreTranscripts, !self.isSearching else { return }
        self.fetch(limit: Self.pageSize, offset: self.model.transcripts.count)
    }

    private func fetch(limit: Int, offset: Int) {
        self.search += 1
        self.isSearching = true
        let search = self.search
        let query = self.model.query
        let store = self.transcripts
        Task { [weak self] in
            let (found, stats) = await Task.detached(priority: .userInitiated) {
                (try? store.search(query, limit: limit + 1, offset: offset), offset == 0 ? try? store.stats(now: .now) : nil)
            }.value
            // A newer search has already started.
            guard let self, search == self.search else { return }
            self.isSearching = false
            guard let found else { return }
            let page = Array(found.prefix(limit))
            self.model.transcripts = offset == 0 ? page : self.model.transcripts + page
            self.model.hasMoreTranscripts = found.count > limit
            if let stats { self.model.stats = stats }
        }
    }

    // MARK: - Languages

    private func install(_ id: String) {
        guard let pack = self.model.packs.first(where: { $0.id == id }), pack.state != .ready else { return }
        if case .downloading = pack.state { return }
        self.show(.downloading(0), pack: id)
        Task { [weak self, packs] in
            do {
                try await packs.install(id) { done in
                    Task { @MainActor in self?.showProgress(done, pack: id) }
                }
                guard let self else { return }
                self.show(.ready, pack: id)
                // The first language, or one that replaces a pack that is gone.
                let ready = Set(self.model.packs.filter { $0.state == .ready }.map(\.id))
                self.model.preferences.packs = self.model.preferences.packs.filter { ready.contains($0) && $0 != id } + [id]
                self.prepare()
            } catch {
                self?.show(.failed(error.localizedDescription), pack: id)
            }
        }
    }

    private func remove(_ id: String) {
        do {
            try self.packs.remove(id)
            self.model.packs = self.packs.catalog()
            self.model.preferences.packs.removeAll { $0 == id }
        } catch {
            self.model.notice = "The language could not be removed"
        }
    }

    private func findAppleModel() {
        Task { [weak self] in
            let state = await AppleSpeech.state()
            guard let self, !self.installsAppleModel else { return }
            self.set(\.appleModel, state)
        }
    }

    private func installAppleModel() {
        guard !self.installsAppleModel else { return }
        self.installsAppleModel = true
        let isHere = self.model.appleModel == .ready
        if !isHere { self.model.appleModel = .downloading(0) }
        Task { [weak self] in
            do {
                try await AppleSpeech.install { done in
                    Task { @MainActor in
                        guard case let .downloading(shown) = self?.model.appleModel, done > shown else { return }
                        self?.model.appleModel = .downloading(done)
                    }
                }
                let state = await AppleSpeech.state()
                self?.model.appleModel = state
            } catch where isHere {
                // It works all the same. macOS may only remove it sooner.
            } catch {
                self?.model.appleModel = .failed("Apple's model could not be downloaded. \(error.localizedDescription)")
            }
            self?.installsAppleModel = false
        }
    }

    private func showProgress(_ done: Double, pack id: String) {
        // Progress reports hop threads, so a late one must not undo "ready".
        guard case let .downloading(shown) = self.model.packs.first(where: { $0.id == id })?.state, done > shown else { return }
        self.show(.downloading(done), pack: id)
    }

    private func show(_ state: LanguagePack.State, pack id: String) {
        guard let index = self.model.packs.firstIndex(where: { $0.id == id }) else { return }
        self.model.packs[index].state = state
    }

    // MARK: - Files

    private func transcribe(_ urls: [URL]) {
        let jobs = urls.map { (AppModel.FileJob(name: $0.lastPathComponent), $0) }
        self.model.files.append(contentsOf: jobs.map(\.0))
        let previous = self.importing
        self.importing = Task { [weak self] in
            await previous?.value
            for (job, url) in jobs { await self?.transcribe(job.id, url) }
        }
    }

    private func transcribe(_ id: UUID, _ url: URL) async {
        // Cleared while it was waiting.
        guard self.model.files.contains(where: { $0.id == id }) else { return }
        self.show(.working(0), file: id)
        let awake = SleepGuard("Transcribing a file")
        defer { withExtendedLifetime(awake) {} }
        do {
            let began = ContinuousClock.now
            let samples = try await AudioFile.samples(of: url)
            let heard = try await self.speech.transcribe(samples) { [weak self] done in
                Task { @MainActor in
                    guard case let .working(shown) = self?.model.files.first(where: { $0.id == id })?.state, done > shown else { return }
                    self?.show(.working(done), file: id)
                }
            }
            let text = self.finisher.finish(heard.text, language: heard.language, destination: Destination(),
                                            vocabulary: self.model.vocabulary, preferences: self.model.preferences)
            guard text.contains(where: { !$0.isWhitespace }) else { return self.show(.failed("No words heard"), file: id) }
            let record = TranscriptRecord(text: text, heard: heard.text, source: .file, place: url.lastPathComponent, language: heard.language,
                                          audioSeconds: Double(samples.count) / 16_000, latencyMilliseconds: (ContinuousClock.now - began).milliseconds)
            self.show(.done(record), file: id)
            if self.model.preferences.keepHistory { self.change { try $0.add(record) } }
        } catch {
            self.show(.failed(error.localizedDescription), file: id)
        }
    }

    private func show(_ state: AppModel.FileJob.State, file id: UUID) {
        guard let index = self.model.files.firstIndex(where: { $0.id == id }) else { return }
        self.model.files[index].state = state
    }

    /// Writing an equal value would still redraw every view that reads it.
    private func set<Value: Equatable>(_ key: ReferenceWritableKeyPath<AppModel, Value>, _ value: Value) {
        if self.model[keyPath: key] != value { self.model[keyPath: key] = value }
    }
}

enum Links {
    static let source = URL(string: "https://github.com/adi-1108/Talkspun")!
}
