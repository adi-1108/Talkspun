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
        guard input.utf8.contains(where: { "`([{<".utf8.contains($0) }) else { return true }
        let source = input as NSString
        return self.enclosed.ranges(in: input).allSatisfy { output.mentions(source.substring(with: $0)) }
    }

    private static let identifiers = NSRegularExpression.fixed(
        #"(?<!\S)\S*[/\\]\S*|\b[\w-]+(?:\.[\w-]{2,})+\b(?:[?#]\S*)?"#
    )
    private static let literals = NSRegularExpression.fixed(#"\bliteral[\s,:“"]+[\p{L}\p{M}\d_'-]+"#)

    /// What a guess about a name or a list may not touch.
    static func vocabularyRanges(in text: String) -> [NSRange] {
        self.ranges(in: text) + self.identifiers.ranges(in: text) + self.enclosed.ranges(in: text) + self.literalRanges(in: text)
    }

    /// What the user's own rules may not touch. "Talkspin.app" and "maria@attract.ai" still get the saved spelling.
    static func literalRanges(in text: String) -> [NSRange] { self.literals.ranges(in: text) }

    static func ranges(in text: String) -> [NSRange] {
        let end = text.utf16.count
        var ranges = self.links.ranges(in: text)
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
