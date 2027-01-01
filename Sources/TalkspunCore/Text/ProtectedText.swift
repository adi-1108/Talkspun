import Foundation

// Links, email addresses, code and brackets. The rules for amounts and emoji leave the first three alone, and cleanup may not
// change what is inside brackets or code.
// Adapted from FluidVoice (GPLv3), FluidTextNormalizer.swift.

enum ProtectedText {
    private static let links = NSRegularExpression.fixed(#"https?://[^\s]+|[\w.+-]+@[^\s]+"#)
    private static let backticks = NSRegularExpression.fixed("`+")

    private static let enclosed = NSRegularExpression.fixed(#"`[^`]+`|\([^()]+\)|\[[^\[\]]+\]|\{[^{}]+\}|<[^<>]+>"#)

    /// Whether everything in brackets or code came through. Only capitals may differ, for a sentence that starts with a bracket.
    static func isKept(from input: String, in output: String) -> Bool {
        guard input.utf8.contains(where: { $0 == 0x60 || $0 == 0x28 || $0 == 0x5B || $0 == 0x7B || $0 == 0x3C }) else { return true }
        let source = input as NSString
        return self.enclosed.ranges(in: input).allSatisfy { output.mentions(source.substring(with: $0)) }
    }

    private static let identifiers = NSRegularExpression.fixed(
        #"(?<!\S)\S*[/\\]\S*|\b[\w-]+(?:\.[\w-]{2,})+\b(?:[?#]\S*)?"#
    )
    private static let literals = NSRegularExpression.fixed(#"\bliteral[\s,:“"]+[\p{L}\p{M}\d_'-]+"#)

    private struct Hints {
        var link = false, tick = false, identifier = false, enclosed = false
    }

    private static func scan(_ text: String) -> Hints {
        var str = text
        return str.withUTF8 { bytes in
            var hints = Hints()
            let count = bytes.count
            for i in 0..<count {
                switch bytes[i] {
                case 0x3A, 0x40: hints.link = true // : @
                case 0x60: hints.tick = true; hints.enclosed = true // `
                case 0x2F, 0x5C: hints.identifier = true // / \
                case 0x28, 0x5B, 0x7B, 0x3C: hints.enclosed = true // ( [ { <
                case 0x2E: // . followed by word/hyphen char (not a sentence period)
                    if i + 1 < count {
                        let next = bytes[i + 1]
                        if (next >= 65 && next <= 90) || (next >= 97 && next <= 122)
                            || (next >= 48 && next <= 57) || next == 45 || next == 95 || next >= 128 {
                            hints.identifier = true
                        }
                    }
                default: break
                }
            }
            return hints
        }
    }

    /// What a guess about a name or a list may not touch.
    static func vocabularyRanges(in text: String) -> [NSRange] {
        let hints = self.scan(text)
        let hasLiteral = text.mentions("literal")
        guard hints.link || hints.tick || hints.identifier || hints.enclosed || hasLiteral else { return [] }
        var result: [NSRange] = []
        if hints.link || hints.tick { result += self.ranges(in: text, link: hints.link, tick: hints.tick) }
        if hints.identifier { result += self.identifiers.ranges(in: text) }
        if hints.enclosed { result += self.enclosed.ranges(in: text) }
        if hasLiteral { result += self.literals.ranges(in: text) }
        return result
    }

    /// What the user's own rules may not touch. "Talkspin.app" and "maria@attract.ai" still get the saved spelling.
    static func literalRanges(in text: String) -> [NSRange] {
        text.mentions("literal") ? self.literals.ranges(in: text) : []
    }

    static func ranges(in text: String) -> [NSRange] {
        let hints = self.scan(text)
        guard hints.link || hints.tick else { return [] }
        return self.ranges(in: text, link: hints.link, tick: hints.tick)
    }

    private static func ranges(in text: String, link: Bool, tick: Bool) -> [NSRange] {
        let end = text.utf16.count
        var ranges = link ? self.links.ranges(in: text) : []
        guard tick else { return ranges }
        let ticks = self.backticks.ranges(in: text)
        // The next run of the same length closes a code span. Looking it up from the back keeps this linear.
        var next: [Int: Int] = [:]
        var closing = [Int?](repeating: nil, count: ticks.count)
        for index in ticks.indices.reversed() {
            closing[index] = next[ticks[index].length]
            next[ticks[index].length] = index
        }
        var index = 0
        while index < ticks.count {
            let start = ticks[index].location
            guard let close = closing[index] else {
                ranges.append(NSRange(start..<end)) // code that was never closed
                break
            }
            ranges.append(NSRange(start..<NSMaxRange(ticks[close])))
            index = close + 1
        }
        return ranges
    }
}

extension NSRegularExpression {
    /// For the patterns written in this folder. A mistake in one stops the first test that uses it.
    static func fixed(_ pattern: String, options: Options = .caseInsensitive) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    func matches(_ text: String) -> [NSTextCheckingResult] {
        self.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    func ranges(in text: String) -> [NSRange] { self.matches(text).map(\.range) }
}

extension NSRange {
    func overlaps(_ other: NSRange) -> Bool { NSIntersectionRange(self, other).length > 0 }
}

extension String {
    /// Ignores the case of plain English letters. Every dictation asks this a dozen times, and `range(of:options:)` took most
    /// of the time in this folder.
    func mentions(_ word: String) -> Bool { self.withCString { strcasestr($0, word) != nil } }
}
