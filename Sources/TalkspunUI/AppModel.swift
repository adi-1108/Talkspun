import Foundation
import Observation
import TalkspunModel

/// Everything the views show. The app fills it from Core, the preview fills it with demo data.
/// Views read these values and call `actions`. They never touch files, audio or the network.
@Observable
public final class AppModel {
    public enum Page: String, CaseIterable, Sendable { case dictate, transcripts, vocabulary, files, settings }

    public struct FileJob: Identifiable, Equatable, Sendable {
        public enum State: Equatable, Sendable { case waiting, working(Double), done(TranscriptRecord), failed(String) }
        public var id: UUID
        public var name: String
        public var state: State
        public init(id: UUID = UUID(), name: String, state: State = .waiting) {
            self.id = id
            self.name = name
            self.state = state
        }
    }

    // Navigation
    public var page = Page.dictate

    // Dictation
    public var phase = Phase.idle
    /// Live draft while listening. Empty until the first words are recognized.
    public var draft = ""
    /// The latest 64 input levels, 0...1, oldest first.
    public var levels = Array(repeating: Float.zero, count: 64)
    public var listeningSince: Date?
    /// The most recent delivery, shown for a moment in the window and the overlay.
    public var latest: TranscriptRecord?
    /// Set when the text went to the clipboard instead of the cursor.
    public var notice: String?

    // Setup
    public var microphone = PermissionState.undecided
    public var typing = PermissionState.undecided
    /// One sentence when the shortcut or typing fails although access was given, for example "Choose Apps" on macOS 27.3
    /// or another app that guards a password field.
    public var typingProblem: String?
    public var packs: [LanguagePack] = []
    public var microphones: [Microphone] = []
    /// Apple's English model. Nil while it is not known, and on Macs that cannot run it.
    public var appleModel: LanguagePack.State?

    // Library
    public var query = ""
    public var transcripts: [TranscriptRecord] = []
    // Unsaved edits outlive recycled rows and navigation, but are never written to disk.
    var corrections: [UUID: String] = [:]
    public var hasMoreTranscripts = false
    public var stats = UsageStats()
    public var vocabulary: [VocabularyEntry] = []
    public var files: [FileJob] = []

    /// Views bind to this directly. The app saves it and applies it when it changes.
    public var preferences = Preferences()

    public var version = "1.0"
    public var actions = AppActions()

    public init() {}

    public var canDictate: Bool {
        self.microphone == .granted && self.packs.contains { self.preferences.packs.contains($0.id) && $0.state == .ready }
    }
}

/// What the views can ask for. Every closure defaults to nothing, so a view never needs the app to run.
public struct AppActions {
    public var toggleDictation: () -> Void = {}
    public var cancelDictation: () -> Void = {}
    public var requestMicrophone: () -> Void = {}
    public var requestTyping: () -> Void = {}
    public var openMicrophoneSettings: () -> Void = {}
    /// The global shortcut pauses while the user records a new one.
    public var setRecordingShortcut: (Bool) -> Void = { _ in }

    public var search: (String) -> Void = { _ in }
    public var loadMoreTranscripts: () -> Void = {}
    public var copy: (String) -> Void = { _ in }
    public var saveTranscript: (TranscriptRecord) throws -> Void = { _ in }
    public var deleteTranscripts: ([UUID]) -> Void = { _ in }
    public var deleteAllTranscripts: () -> Void = {}

    public var saveVocabulary: (VocabularyEntry) -> Void = { _ in }
    public var deleteVocabulary: (UUID) -> Void = { _ in }

    public var transcribeFiles: ([URL]) -> Void = { _ in }
    public var clearFiles: () -> Void = {}

    public var installPack: (String) -> Void = { _ in }
    public var removePack: (String) -> Void = { _ in }
    public var installAppleModel: () -> Void = {}
    public var openSource: () -> Void = {}

    public init() {}
}
