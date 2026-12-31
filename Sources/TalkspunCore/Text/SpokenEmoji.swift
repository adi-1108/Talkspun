import Foundation

// "fire emoji" becomes 🔥. "literal fire emoji" keeps the words. The names are in Resources/spoken-emoji.json.
// Adapted from FluidVoice (GPLv3), SpokenEmojiRules.swift.

struct SpokenEmoji {
    private struct Catalog: Decodable {
        /// Lowercase names of at most five words.
        let names: [String: String]
        /// Known longer names. Without this list only their last words would turn into some other emoji.
        let unsupportedNames: [String]
    }

    private struct Match {
        let range: NSRange
        let emoji: String
        /// The words to keep when the user said "literal" first.
        var literal: String?
    }

    /// Nil when the text cannot name an emoji. The catalog is read the first time somebody says "emoji".
    static func rules(for text: String) -> SpokenEmoji? {
        !text.mentions("emoji") ? nil : self.shared
    }

    private static let shared = CoreResources.url("spoken-emoji", "json").flatMap { try? Data(contentsOf: $0) }.flatMap(SpokenEmoji.init)
    private static let words = NSRegularExpression.fixed(#"[\p{L}\p{M}\p{N}]+"#)
    private static let longestName = 5

    let names: [String: String]
    private let unsupported: NSRegularExpression

    init?(data: Data) {
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return nil }
        self.names = catalog.names
        let phrases = catalog.unsupportedNames.map { $0.replacingOccurrences(of: " ", with: #"[ \t-]+"#) }
        self.unsupported = .fixed(#"\b(?:"# + phrases.joined(separator: "|") + #")[ \t]+emoji\b"#)
    }

    /// `finished` is true after cleanup. Only then does "literal fire emoji" lose the word "literal".
    func apply(to text: String, finished: Bool) -> String {
        let result = NSMutableString(string: text)
        for match in self.matches(in: text).reversed() where match.literal == nil || finished {
            result.replaceCharacters(in: match.range, with: match.literal ?? match.emoji)
        }
        return result as String
    }

    /// The names after "literal", in order.
    func literalNames(in text: String) -> [String] {
        self.matches(in: text).compactMap { $0.literal?.lowercased().split { " \t-".contains($0) }.joined(separator: " ") }
    }

    private func matches(in text: String) -> [Match] {
        let source = text as NSString
        let words = Self.words.ranges(in: text)
        func word(_ index: Int) -> String { source.substring(with: words[index]).lowercased() }
        func adjacent(_ index: Int) -> Bool {
            let gap = NSRange(NSMaxRange(words[index - 1])..<words[index].location)
            return gap.length > 0 && source.substring(with: gap).allSatisfy { " \t-".contains($0) }
        }
        let protected = ProtectedText.ranges(in: text) + self.unsupported.ranges(in: text)
        var matches: [Match] = []
        var used = 0
        for trigger in words.indices where word(trigger) == "emoji" {
            var first = trigger
            while first > 0, trigger - first < Self.longestName, words[first - 1].location >= used, adjacent(first) { first -= 1 }
            // The longest name wins.
            guard let (start, emoji) = (first..<trigger).lazy.compactMap({ start in
                self.names[(start..<trigger).map(word).joined(separator: " ")].map { (start, $0) }
            }).first else { continue }
            let range = NSRange(words[start].location..<NSMaxRange(words[trigger]))
            guard !protected.contains(where: range.overlaps), !Self.isIdentifier(source, before: range.location),
                  !Self.isIdentifier(source, after: NSMaxRange(range)) else { continue }
            if start > 0, word(start - 1) == "literal", adjacent(start) {
                guard !Self.isIdentifier(source, before: words[start - 1].location) else { continue }
                let whole = NSRange(words[start - 1].location..<NSMaxRange(range))
                matches.append(Match(range: whole, emoji: emoji, literal: source.substring(with: range)))
            } else {
                matches.append(Match(range: range, emoji: emoji))
            }
            used = NSMaxRange(range)
        }
        return matches
    }

    /// `my_fire emoji`, `/fire emoji` and `fire emoji.png` are names of things.
    private static func isIdentifier(_ text: NSString, before index: Int) -> Bool {
        index > 0 && "_./@#\\-".contains(text.substring(with: NSRange(location: index - 1, length: 1)))
    }

    private static func isIdentifier(_ text: NSString, after index: Int) -> Bool {
        guard index < text.length else { return false }
        let next = text.substring(with: NSRange(location: index, length: 1))
        guard [".", "'", "’"].contains(next) else { return "_/@#\\-".contains(next) }
        guard index + 1 < text.length else { return false }
        return text.substring(with: NSRange(location: index + 1, length: 1)).contains { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}
