import Foundation

// The seams between the layers. Core implements them, the app wires them, tests replace them.

/// Mono Float32 samples at 16 kHz, appended by the audio thread and read by the recognizer.
public final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []

    public init() {}

    public var count: Int { self.lock.withLock { self.samples.count } }
    public func append(_ new: [Float]) { self.lock.withLock { self.samples.append(contentsOf: new) } }
    public func all() -> [Float] { self.lock.withLock { self.samples } }
    public func clear() { self.lock.withLock { self.samples.removeAll() } }

    /// Empty when the range is not fully recorded yet.
    public func range(from start: Int, count: Int) -> [Float] {
        self.lock.withLock {
            guard start >= 0, count > 0, start <= self.samples.count, count <= self.samples.count - start else { return [] }
            return Array(self.samples[start..<(start + count)])
        }
    }
}

public protocol AudioCapturing: AnyObject, Sendable {
    /// Every input the user can pick, without virtual aggregate devices.
    func microphones() -> [Microphone]
    /// Starts filling a new buffer. `level` runs on an audio thread with 0...1, about 30 times a second.
    /// `failure` runs once if the device goes away and no other input can take over.
    func start(microphoneID: String?, level: @escaping @Sendable (Float) -> Void,
               failure: @escaping @Sendable (String) -> Void) async throws -> SampleBuffer
    /// Stops and returns every sample recorded since `start`, including the last partial block.
    func stop() async -> [Float]
}

public struct RecognizedSpeech: Equatable, Sendable {
    public struct Word: Equatable, Codable, Sendable {
        public var text: String
        public var start: Double
        public var end: Double
        public init(text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    public var text: String
    public var words: [Word]
    /// The pack that decoded it, and the language it wrote.
    public var packID: String?
    public var language: String?
    public init(text: String, words: [Word] = [], packID: String? = nil, language: String? = nil) {
        self.text = text
        self.words = words
        self.packID = packID
        self.language = language
    }
}

public protocol SpeechRecognizing: AnyObject, Sendable {
    /// Loads the installed packs. Throws when none of `packs` is on disk. `muted` languages are never heard.
    func prepare(packs: [String], muted: Set<String>) async throws
    /// Names and rare words to listen for, most important first. Used from the next recording on.
    func listen(for words: [String])
    /// Touches the weights so the first decode is not cold. Returns at once.
    func warmUp()
    /// Decodes finished sentences while the user is still talking.
    func begin(utterance: Int, buffer: SampleBuffer)
    /// A fast draft of the audio so far, for the live preview. Nil when the final pass needs the engine.
    func preview(_ samples: [Float]) async -> String?
    /// The final text. Reuses the work done since `begin`. Same result as `transcribe`, only sooner.
    func finish(utterance: Int, samples: [Float]) async throws -> RecognizedSpeech
    func cancel(utterance: Int)
    /// One pass over complete audio, for files.
    func transcribe(_ samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> RecognizedSpeech
}

public protocol PackManaging: AnyObject, Sendable {
    /// The whole catalog with its state on disk. The default pack comes first.
    func catalog() -> [LanguagePack]
    /// Downloads, checks SHA-256, unpacks and installs one pack with the shared helper models.
    func install(_ id: String, progress: @escaping @Sendable (Double) -> Void) async throws
    func remove(_ id: String) throws
}

/// Where the text is going. Used for spacing, literal commands and history.
public struct Destination: Equatable, Sendable {
    public var appName: String
    public var bundleID: String?
    public var windowTitle: String?
    public var processID: Int32?
    /// Text just before the cursor, when the app exposes it.
    public var precedingText: String
    /// Tells the inserter which field this was, because a new recording can start before the last text is delivered.
    public var fieldID: Int
    public var terminalField = false

    public var isTerminal: Bool {
        let names = ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm", "hyper",
                     "tabby", "termius", "rio", "rio-terminal", "contour", "shell", "powershell", "ssh", "waveterm",
                     "wave", "terminator", "xterm", "cmux"]
        let bundles = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty",
                       "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
                       "com.termicorp.termius", "com.raphaelamorim.rio", "com.cmuxterm.app", "dev.waveterm.waveterm"]
        return self.terminalField || names.contains(self.appName.lowercased()) || bundles.contains(self.bundleID?.lowercased() ?? "")
    }

    public init(appName: String = "", bundleID: String? = nil, windowTitle: String? = nil,
                processID: Int32? = nil, precedingText: String = "", fieldID: Int = 0) {
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.processID = processID
        self.precedingText = precedingText
        self.fieldID = fieldID
    }
}

public protocol TextFinishing: AnyObject, Sendable {
    func warmUp()
    /// Speech model output in, text to deliver out. Never throws: on any doubt it returns the words as heard.
    /// `language` is what the speech model heard, such as "de". Nil when it is not known.
    func finish(_ heard: String, language: String?, destination: Destination, vocabulary: [VocabularyEntry],
                preferences: Preferences) -> String
}

public enum InsertOutcome: Equatable, Sendable {
    case inserted
    /// The text is on the clipboard because typing access is missing or the app refused it.
    case copied(reason: String)
}

public protocol TextInserting: AnyObject, Sendable {
    /// Call when recording starts, so text goes to the app the user was in.
    func currentDestination() async -> Destination
    /// Puts the text at the cursor and restores the clipboard.
    func insert(_ text: String, into destination: Destination) async -> InsertOutcome
}

public enum ShortcutEvent: Equatable, Sendable { case pressed, released, cancelled }

public protocol ShortcutListening: AnyObject, Sendable {
    /// `event` runs on the main thread. `cancelled` is Escape during a recording, or another key that joined a
    /// modifiers-only shortcut (⌥E for é). False when access is missing.
    @MainActor func start(_ shortcut: Shortcut, event: @escaping @MainActor (ShortcutEvent) -> Void) -> Bool
    @MainActor func stop()
    /// Escape is only taken from other apps while this is true.
    @MainActor var capturesEscape: Bool { get set }
    /// A sentence for the user while another app blocks every global shortcut, or nil.
    @MainActor var blocked: String? { get }
    @MainActor var onBlockedChange: ((String?) -> Void)? { get set }
}

public protocol TranscriptStoring: AnyObject, Sendable {
    func add(_ record: TranscriptRecord) throws
    /// Newest first. An empty query returns everything. Every word must match, in any order, ignoring case and accents.
    func search(_ query: String, limit: Int, offset: Int) throws -> [TranscriptRecord]
    func delete(_ ids: [UUID]) throws
    func deleteAll() throws
    func stats(now: Date) throws -> UsageStats
}

public protocol PermissionChecking: AnyObject, Sendable {
    var microphone: PermissionState { get }
    /// Accessibility. macOS 27.0 calls it "Device Control and Data Access", 27.3 "System & App Protection Override".
    var typing: PermissionState { get }
    /// Why typing does not work although the app is in the list, in words for the user.
    var typingProblem: String? { get }
    func requestMicrophone() async -> Bool
    /// Shows the system prompt the first time, then opens the right settings pane.
    @MainActor func requestTyping()
    @MainActor func openMicrophoneSettings()
}
