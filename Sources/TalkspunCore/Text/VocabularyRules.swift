import Foundation
import TalkspunModel

// Writes the user's own words the way they spelled them. Whole words only.
// Adapted from FluidVoice (GPLv3), DictionaryReplacementRule.swift and ASRService.swift.

struct VocabularyRules {
    struct Rule {
        fileprivate let spoken: NSRegularExpression
        /// ASCII literal for fast substring pre-check before running `spoken`, or nil for non-ASCII patterns.
        fileprivate let needle: String?
        fileprivate let caseSensitive: Bool
        fileprivate let written: String
        fileprivate let output: NSRegularExpression
        /// Finds text that is already right, for an entry like "voice" → "Spun Voice" that would otherwise grow every time.
        fileprivate let finished: NSRegularExpression?
        /// Set when the rule only changes capitals or punctuation of one exact spelling, like "a.m." → "am".
        fileprivate let anyCase: NSRegularExpression?
    }

    private let rules: [Rule]
    private let anyCaseRules: [Rule]
    private let commandRules: [Rule]
    private let commandSpellings: [(needle: String?, regex: NSRegularExpression)]
    let names: NameMatcher

    func commandExclusions(in text: String) -> [NSRange] {
        guard !self.commandRules.isEmpty || !self.commandSpellings.isEmpty else { return [] }
        var ranges: [NSRange] = []
        for rule in self.commandRules {
            if let needle = rule.needle, !text.mentions(needle) { continue }
            ranges += rule.spoken.ranges(in: text)
        }
        for item in self.commandSpellings {
            if let needle = item.needle, !text.mentions(needle) { continue }
            ranges += item.regex.ranges(in: text)
        }
        return ranges
    }

    /// Longer phrases first, so "new york city" wins over "new york".
    init(_ entries: [VocabularyEntry]) {
        self.names = NameMatcher(entries)
        // A saved "Dash" protects the name but leaves the command "dash" available.
        // Only entries that could overlap a list/break marker need to be checked during SpokenLists parsing.
        var commandSpellings: [(needle: String?, regex: NSRegularExpression)] = []
        for entry in entries where !entry.written.trimmed.isEmpty {
            if SpokenLists.mayOverlapCommand(entry.written) {
                let needle = entry.written.utf8.allSatisfy({ $0 < 128 }) ? entry.written : nil
                commandSpellings.append((needle, Self.wholeWords(entry.written, caseSensitive: true)))
            }
        }
        self.commandSpellings = commandSpellings
        let compiled = entries.flatMap(Self.compile).sorted { $0.spoken.pattern.utf16.count > $1.spoken.pattern.utf16.count }
        self.rules = compiled
        self.anyCaseRules = compiled.filter { $0.anyCase != nil }
        self.commandRules = compiled.filter { rule in
            rule.needle.map(SpokenLists.mayOverlapCommand) ?? true
        }
    }

    /// `opening` is the exact-spelling rule that matched the first word, for `restoreSpelling`.
    func apply(to text: String) -> (text: String, opening: Rule?, exact: [NSRegularExpression]) {
        guard !self.rules.isEmpty else { return (text, nil, []) }
        var text = text, opening: Rule?, exact: [NSRegularExpression] = []
        var protected: [NSRange]?
        for rule in self.rules {
            if let needle = rule.needle, !text.mentions(needle) { continue }
            let currentProtected = protected ?? ProtectedText.literalRanges(in: text)
            protected = currentProtected
            let next = Self.replace(rule, in: text, protected: currentProtected)
            guard next != text else { continue }
            if rule.anyCase != nil, Self.firstWord(of: text, matches: rule.spoken) != nil { opening = rule }
            if !rule.written.trimmed.isEmpty { exact.append(rule.output) }
            text = next
            protected = nil
        }
        return (text, opening, exact)
    }

    /// Cleanup can undo capitals and dots. Rules that change the words themselves run only once, before cleanup.
    func restoreSpelling(in text: String, opening: Rule?) -> String {
        guard !self.anyCaseRules.isEmpty || opening != nil else { return text }
        let text = self.anyCaseRules.reduce(text) { current, rule in
            if let needle = rule.needle, !current.mentions(needle) { return current }
            return Self.replace(rule, in: current, protected: ProtectedText.literalRanges(in: current))
        }
        // Cleanup also capitalizes the first word: "am" is "Am" now, but a normal "Am I late?" must stay.
        guard let opening, let anyCase = opening.anyCase, let range = Self.firstWord(of: text, matches: anyCase),
              !ProtectedText.literalRanges(in: text).contains(where: range.overlaps) else { return text }
        return (text as NSString).replacingCharacters(in: range, with: opening.written)
    }

    private static func replace(_ rule: Rule, in text: String, protected: [NSRange]) -> String {
        let finished = rule.finished?.ranges(in: text) ?? []
        let ranges = rule.spoken.ranges(in: text).filter { range in
            !protected.contains(where: range.overlaps) && !finished.contains { NSUnionRange($0, range) == $0 && $0.length > range.length }
        }
        guard !ranges.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for range in ranges.reversed() { result.replaceCharacters(in: range, with: rule.written) }
        return result as String
    }

    private static func firstWord(of text: String, matches regex: NSRegularExpression) -> NSRange? {
        guard let letter = text.firstIndex(where: \.isLetter), let match = regex.ranges(in: text).first else { return nil }
        return match.contains(NSRange(letter...letter, in: text).location) ? match : nil
    }

    private static func compile(_ entry: VocabularyEntry) -> [Rule] {
        entry.spoken.map(\.trimmed).filter { !$0.isEmpty }.map { spoken in
            // A line break or a tab takes the place of the spaces around it.
            let isSpace = !entry.written.isEmpty && entry.written.allSatisfy(\.isWhitespace)
            let regex = self.wholeWords(spoken, caseSensitive: entry.caseSensitive, around: isSpace ? #"[ \t]*"# : "")
            let grows = regex.ranges(in: entry.written).contains { $0.length < entry.written.utf16.count }
            let sameWords = !spoken.lettersAndDigits.isEmpty && spoken.lettersAndDigits == entry.written.lettersAndDigits
            let needle = spoken.utf8.allSatisfy({ $0 < 128 }) ? spoken : nil
            return Rule(spoken: regex, needle: needle, caseSensitive: entry.caseSensitive, written: entry.written,
                        output: self.wholeWords(entry.written, caseSensitive: false),
                        finished: grows ? self.wholeWords(entry.written, caseSensitive: entry.caseSensitive) : nil,
                        anyCase: entry.caseSensitive && sameWords ? self.wholeWords(entry.written, caseSensitive: false) : nil)
        }
    }

    private static func wholeWords(_ text: String, caseSensitive: Bool, around: String = "") -> NSRegularExpression {
        func edge(_ scalar: Unicode.Scalar?) -> String {
            scalar.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" } == true ? #"\b"# : ""
        }
        let scalars = text.unicodeScalars
        let pattern = around + edge(scalars.first) + NSRegularExpression.escapedPattern(for: text) + edge(scalars.last) + around
        return .fixed(pattern, options: caseSensitive ? [] : .caseInsensitive)
    }
}

extension String {
    var trimmed: String { self.trimmingCharacters(in: .whitespacesAndNewlines) }

    fileprivate var lettersAndDigits: String {
        String(String.UnicodeScalarView(self.unicodeScalars.filter(CharacterSet.alphanumerics.contains))).lowercased()
    }
}
