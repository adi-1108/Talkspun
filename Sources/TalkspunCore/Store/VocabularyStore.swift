import Foundation
import TalkspunModel

/// Keeps the user's own words in one JSON file.
public final class VocabularyStore: Sendable {
    public enum Problem: Error, LocalizedError, Equatable {
        case nothingSpoken
        case nothingWritten
        /// Two entries would fight over the same words.
        case duplicate(String)

        public var errorDescription: String? {
            switch self {
            case .nothingSpoken: "Add at least one word that you say."
            case .nothingWritten: "Add the text to write."
            case let .duplicate(words): "“\(words)” is already in your vocabulary."
            }
        }
    }

    private let file: JSONFile<[VocabularyEntry]>

    public init(url: URL) { self.file = JSONFile(url: url) }

    /// Empty when there is no file. A damaged file stays in the folder under another name.
    public func load() -> [VocabularyEntry] { self.file.load().value ?? [] }

    /// Returns the entries as they were saved, without spaces around the words. Saves nothing when one of them has a problem.
    @discardableResult
    public func save(_ entries: [VocabularyEntry]) throws -> [VocabularyEntry] {
        let entries = try Self.validated(entries)
        try self.file.save(entries)
        return entries
    }

    public static func validated(_ entries: [VocabularyEntry]) throws -> [VocabularyEntry] {
        /// The exact spellings by their lowercase form. Nil marks an entry that ignores case.
        var taken: [String: [String?]] = [:]
        var names = Set<String>()
        return try entries.map { entry in
            var entry = entry
            let hasAliases = !entry.spoken.isEmpty
            entry.spoken = entry.spoken.map(\.trimmed).filter { !$0.isEmpty }
            // "new line" → a line break is a useful entry, so spaces only go when there is something else.
            if !entry.written.trimmed.isEmpty { entry.written = entry.written.trimmed }
            guard !entry.written.isEmpty else { throw Problem.nothingWritten }
            if entry.spoken.isEmpty {
                guard !hasAliases, !entry.written.trimmed.isEmpty, !entry.caseSensitive else { throw Problem.nothingSpoken }
                guard names.insert(entry.written.lowercased()).inserted else { throw Problem.duplicate(entry.written) }
            }
            for spoken in entry.spoken {
                // "US" and "us" can live next to each other when both entries look at the case.
                let exact = entry.caseSensitive ? spoken : nil
                let others = taken[spoken.lowercased(), default: []]
                if others.contains(where: { $0 == nil || exact == nil || $0 == exact }) { throw Problem.duplicate(spoken) }
                taken[spoken.lowercased()] = others + [exact]
            }
            return entry
        }
    }
}
