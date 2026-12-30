import Foundation

// "five euros and fifty cents" becomes "€5.50", "seven billion parameters" becomes "7B parameters".
// Runs before and after cleanup, because cleanup may spell a number out again.
// Adapted from FluidVoice (GPLv3), DictationQuantityFormatter.swift.

enum Quantities {
    private static let number = NumberWords.pattern
    private static let start = #"(?<![\p{L}\p{M}\p{N}_.,€£$+/@#\\−-])"#
    private static let end = #"(?![\p{L}\p{M}\p{N}_/@#\\-]|\.+[\p{L}\p{M}\p{N}_]|['’][\p{L}\p{M}\p{N}_])"#

    /// The possessive `?+` keeps "and fifty cents" attached when the end does not fit. Otherwise only the euros would change.
    private static let money = regex(
        "(\(number))[ \\t]+(euros?|dollars?|British pounds?|pounds? sterling|pounds?)(?![ \\t]+cents?\\b)"
            + "(?:[ \\t]+and[ \\t]+(\(number))[ \\t]+(cents?|pence|penny))?+"
    )
    private static let cents = regex("(\(number))[ \\t]+(euro cents?|US cents?|pence|penny)")
    private static let parameters = regex("(\(number))[ \\t]*(b|m)?[ \\t]+parameters?")
    private static let speed = regex("(\(number))[ \\t]+tokens?(?:[ \\t]+per[ \\t]+second|[ \\t]*/[ \\t]*(?:second|sec|s))")
    /// The end of a longer number that `NumberWords` does not know, such as "two trillion five euros".
    private static let numberBefore = NSRegularExpression.fixed(
        "\\b(?:" + NumberWords.wordPattern.replacingOccurrences(of: "|and", with: "")
            + "|trillion|quadrillion|quintillion|minus|negative|plus)[ \\t-]+(?:and[ \\t]+)?$"
    )

    private static func regex(_ pattern: String) -> NSRegularExpression { .fixed(self.start + pattern + self.end) }

    static func format(_ text: String) -> String {
        var text = text
        func says(_ units: String...) -> Bool { units.contains { text.mentions($0) } }
        if says("euro", "dollar", "pound") { text = self.replace(self.money, in: text, with: self.amount) }
        if says("cent", "pence", "penny") {
            text = self.replace(self.cents, in: text, except: self.money) { groups in
                guard let value = groups.number(1), value.isWhole, value < 100 else { return nil }
                if groups[2].hasPrefix("pen") { return "\(value)p" }
                return (groups[2].hasPrefix("euro") ? "€" : "$") + (value / 100).money(cents: true)
            }
        }
        if says("parameter") { text = self.replace(self.parameters, in: text, with: self.parameterCount) }
        if says("token") {
            text = self.replace(self.speed, in: text) { groups in
                groups.number(1).map { "\($0) \($0 == 1 ? "token" : "tokens") per second" }
            }
        }
        return text
    }

    private static func amount(_ groups: Groups) -> String? {
        guard let whole = groups.number(1) else { return nil }
        let unit = groups[2], small = groups[4]
        let symbol = unit.hasPrefix("euro") ? "€" : unit.hasPrefix("dollar") ? "$" : "£"
        // "Five pounds" can be a weight. Pence or "sterling" makes it money.
        if unit == "pound" || unit == "pounds", !small.hasPrefix("pen") { return nil }
        var value = whole
        if !small.isEmpty {
            guard let cents = groups.number(3), cents < 100, cents.isWhole, whole.isWhole,
                  small.hasPrefix("pen") == (symbol == "£") else { return nil }
            value += cents / 100
        }
        guard (value * 100).isWhole else { return nil }
        // "$2.5 million" reads better than "$2500000".
        for (name, scale) in [("billion", 1_000_000_000), ("million", 1_000_000)] as [(String, Decimal)] where groups[1].hasSuffix(name) && small.isEmpty {
            return "\(symbol)\(value / scale) \(name)"
        }
        return symbol + value.money(cents: !small.isEmpty, grouped: groups[1].contains(",") || value >= 10000)
    }

    private static func parameterCount(_ groups: Groups) -> String? {
        guard var value = groups.number(1) else { return nil }
        if !groups[2].isEmpty {
            // "Seven million b parameters" is a mishearing.
            guard !["thousand", "million", "billion"].contains(where: groups[1].contains) else { return nil }
            value *= groups[2] == "b" ? 1_000_000_000 : 1_000_000
        }
        guard value.isWhole else { return nil }
        if value >= 1_000_000_000 { return "\(value / 1_000_000_000)B parameters" }
        if value >= 1_000_000 { return "\(value / 1_000_000)M parameters" }
        return value == 1 ? "1 parameter" : "\(value) parameters"
    }

    /// The groups of one match, lowercase. A group that is missing is empty.
    private struct Groups {
        let match: NSTextCheckingResult
        let text: NSString

        subscript(_ index: Int) -> String {
            let range = self.match.range(at: index)
            return range.location == NSNotFound ? "" : self.text.substring(with: range).lowercased()
        }

        func number(_ index: Int) -> Decimal? { NumberWords.value(of: self[index]) }
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, except other: NSRegularExpression? = nil,
                                with replacement: (Groups) -> String?) -> String {
        let matches = regex.matches(text)
        guard !matches.isEmpty else { return text }
        let source = text as NSString, result = NSMutableString(string: text)
        let protected = ProtectedText.ranges(in: text) + (other?.ranges(in: text) ?? [])
        for match in matches.reversed() where !protected.contains(where: match.range.overlaps) {
            let start = max(0, match.range.location - 32)
            let before = source.substring(with: NSRange(start..<match.range.location))
            if self.numberBefore.matches(before).isEmpty, let new = replacement(Groups(match: match, text: source)) {
                result.replaceCharacters(in: match.range, with: new)
            }
        }
        return result as String
    }
}

private extension Decimal {
    var isWhole: Bool {
        var value = self, rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return value == rounded
    }

    /// Two decimals when there are any. `grouped` writes 1,200 the way it was heard.
    func money(cents: Bool, grouped: Bool = false) -> String {
        let parts = "\(self)".split(separator: ".")
        var whole = String(parts[0])
        if grouped {
            for offset in stride(from: whole.count - 3, to: 0, by: -3) { whole.insert(",", at: whole.index(whole.startIndex, offsetBy: offset)) }
        }
        guard parts.count > 1 else { return whole + (cents ? ".00" : "") }
        return whole + "." + parts[1] + (parts[1].count < 2 ? "0" : "")
    }
}
