import Foundation

/// Everything the user can change. Stored as one JSON value, so a missing key falls back to its default.
public struct Preferences: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Sendable { case system, light, dark }
    public enum OverlayPlace: String, Codable, CaseIterable, Sendable { case bottom, top, hidden }

    public var shortcut = Shortcut.standard
    public var activation = Shortcut.Activation.automatic
    /// Nil follows the system input device.
    public var microphoneID: String?
    /// Language pack IDs in order of preference.
    public var packs = ["en-ru-uk"]
    /// Codes of languages that an installed pack knows, but the user does not speak. They are never heard by mistake.
    public var mutedLanguages: Set<String> = []
    /// Let Apple's transcriber write the final English text. Needs macOS 26.
    public var accurate = false
    /// Fix fillers, repeats, self-corrections and punctuation with the local cleanup model.
    public var cleanup = true
    /// Write "literal comma", "literal new line" or "fire emoji" as the symbol.
    public var spokenSymbols = true
    public var lists = true
    /// Match similar spellings in addition to the user's exact rules.
    public var automaticMatching = true
    public var sounds = true
    public var overlay = OverlayPlace.bottom
    public var appearance = Appearance.system
    public var keepHistory = true
    public var launchAtLogin = false
    /// Set once the welcome steps are finished.
    public var welcomed = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let base = Preferences()
        func read<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value {
            (try? values.decodeIfPresent(Value.self, forKey: key)) ?? fallback
        }
        self.shortcut = read(.shortcut, base.shortcut)
        self.activation = read(.activation, base.activation)
        self.microphoneID = try? values.decodeIfPresent(String.self, forKey: .microphoneID)
        self.packs = read(.packs, base.packs)
        self.mutedLanguages = read(.mutedLanguages, base.mutedLanguages)
        self.accurate = read(.accurate, base.accurate)
        self.cleanup = read(.cleanup, base.cleanup)
        self.spokenSymbols = read(.spokenSymbols, base.spokenSymbols)
        self.lists = read(.lists, base.lists)
        self.automaticMatching = read(.automaticMatching, base.automaticMatching)
        self.sounds = read(.sounds, base.sounds)
        self.overlay = read(.overlay, base.overlay)
        self.appearance = read(.appearance, base.appearance)
        self.keepHistory = read(.keepHistory, base.keepHistory)
        self.launchAtLogin = read(.launchAtLogin, base.launchAtLogin)
        self.welcomed = read(.welcomed, base.welcomed)
    }
}
