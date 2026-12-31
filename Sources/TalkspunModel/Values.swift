import Foundation

/// What the app is doing right now. One value drives the window, the menu bar and the overlay.
public enum Phase: Equatable, Sendable {
    case idle
    case starting
    case listening
    case finishing
    case failed(String)

    public var isActive: Bool { self == .starting || self == .listening || self == .finishing }
}

/// One finished dictation or imported file.
public struct TranscriptRecord: Identifiable, Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case dictation, file }

    public var id: UUID
    public var date: Date
    /// The text that was delivered.
    public var text: String
    /// What the speech model heard, before cleanup.
    public var heard: String
    public var source: Source
    /// The app that received the text, or the name of the imported file.
    public var place: String
    public var bundleID: String?
    public var language: String?
    public var audioSeconds: Double
    /// Time from the end of speech to finished text.
    public var latencyMilliseconds: Double

    public init(id: UUID = UUID(), date: Date = .now, text: String, heard: String, source: Source = .dictation,
                place: String = "", bundleID: String? = nil, language: String? = nil,
                audioSeconds: Double = 0, latencyMilliseconds: Double = 0) {
        self.id = id
        self.date = date
        self.text = text
        self.heard = heard
        self.source = source
        self.place = place
        self.bundleID = bundleID
        self.language = language
        self.audioSeconds = audioSeconds
        self.latencyMilliseconds = latencyMilliseconds
    }

    public static func isNumberMarker(_ word: Substring) -> Bool {
        word.last == "." && word.count > 1 && word.dropLast().allSatisfy(\.isNumber)
    }

    public var words: Int {
        self.text.split(whereSeparator: \.isNewline).reduce(0) { count, line in
            let words = line.split(whereSeparator: \.isWhitespace)
            let numbered = words.count > 1 && Self.isNumberMarker(words[0])
            return count + words.dropFirst(numbered ? 1 : 0).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
        }
    }
}

/// A preferred spelling, with optional ways the speech model has heard it.
public struct VocabularyEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var spoken: [String]
    public var written: String
    public var caseSensitive: Bool

    /// Shortcuts that expand to ordinary phrases are only ever applied to their explicit aliases.
    public var isNameCandidate: Bool {
        self.spoken.isEmpty || !self.written.lowercased().split(whereSeparator: { !$0.isLetter })
            .allSatisfy { EnglishWords.contains(String($0)) }
    }

    public init(id: UUID = UUID(), spoken: [String] = [], written: String, caseSensitive: Bool = false) {
        self.id = id
        self.spoken = spoken
        self.written = written
        self.caseSensitive = caseSensitive
    }
}

/// A downloadable speech model that covers a few related languages.
public struct LanguagePack: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case available
        case downloading(Double)
        case ready
        case failed(String)
    }

    /// Language codes joined by dashes, for example `en-ru-uk`.
    public var id: String
    /// Display names in file order, for example `["English", "Russian", "Ukrainian"]`.
    public var languages: [String]
    /// The same languages as codes.
    public var codes: [String] { self.id.split(separator: "-").map(String.init) }
    public var downloadBytes: Int64
    public var state: State

    public init(id: String, languages: [String], downloadBytes: Int64, state: State = .available) {
        self.id = id
        self.languages = languages
        self.downloadBytes = downloadBytes
        self.state = state
    }

    /// A first guess at what the user does not speak, from the languages the Mac is set up for (`en-IN`, `ru`). Empty
    /// when none of them is in this pack.
    public func unspoken(on macLanguages: [String]) -> Set<String> {
        let spoken = Set(macLanguages.map { String($0.prefix { $0 != "-" && $0 != "_" }) })
        return spoken.isDisjoint(with: self.codes) ? [] : Set(self.codes).subtracting(spoken)
    }
}

public struct Microphone: Identifiable, Hashable, Sendable {
    /// The Core Audio device UID.
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum PermissionState: Equatable, Sendable { case granted, denied, undecided }

public struct UsageStats: Equatable, Sendable {
    public var wordsToday: Int
    public var wordsTotal: Int
    /// Words for each of the last seven days, oldest first, today last.
    public var week: [Int]
    /// Spoken words per minute over all dictations. Nil until there is enough speech.
    public var wordsPerMinute: Int?
    /// Median time from the end of speech to finished text, for the latest dictations.
    public var medianLatencyMilliseconds: Double?

    public init(wordsToday: Int = 0, wordsTotal: Int = 0, week: [Int] = Array(repeating: 0, count: 7),
                wordsPerMinute: Int? = nil, medianLatencyMilliseconds: Double? = nil) {
        self.wordsToday = wordsToday
        self.wordsTotal = wordsTotal
        self.week = week
        self.wordsPerMinute = wordsPerMinute
        self.medianLatencyMilliseconds = medianLatencyMilliseconds
    }
}
