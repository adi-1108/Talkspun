import Foundation

// English number words to values: "one hundred and twenty point five" is 120.5. Anything unusual is nil and stays text.
// Adapted from FluidVoice (GPLv3), DictationNumberParser.swift.

enum NumberWords {
    private static let small: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
        "eighty": 80, "ninety": 90,
    ]
    private static let scales: [String: Decimal] = ["thousand": 1000, "million": 1_000_000, "billion": 1_000_000_000]
    private static let locale = Locale(identifier: "en_US_POSIX")

    private static let digits = #"[0-9]+(?:,[0-9]{3})*(?:\.[0-9]+)?"#
    private static let smallPattern = small.keys.sorted().joined(separator: "|")
    /// One word that can be part of a number.
    static let wordPattern = "(?:\(digits)|\(smallPattern)|hundred|thousand|million|billion|and|point)"
    /// A whole number of up to 16 words.
    static let pattern = "(?:\(digits)|\(smallPattern)|a(?=[ \\t]+(?:hundred|thousand)\\b))(?:[ \\t-]+\(wordPattern)){0,15}"

    static func value(of text: String) -> Decimal? {
        var words = text.lowercased().split { $0 == " " || $0 == "\t" || $0 == "-" }.map(String.init)
        if words.count > 1, words[0] == "a" { words[0] = "one" } // "a hundred and fifty"
        guard !words.isEmpty, words.count <= 16, words.allSatisfy({ $0.count <= 18 }) else { return nil }
        var total: Decimal = 0, group: [String] = [], lastScale: Decimal = 1_000_000_000_000
        for word in words {
            guard let scale = self.scales[word] else { group.append(word); continue }
            guard scale < lastScale, let value = self.group(group), value > 0, value < 1000 else { return nil }
            total += value * scale
            lastScale = scale
            group = []
        }
        if group.first == "and", total > 0 {
            group.removeFirst()
            guard !group.isEmpty else { return nil }
        }
        if group.isEmpty { return total }
        guard let tail = self.group(group), tail < lastScale else { return nil }
        return total + tail
    }

    /// The part between two scales: "seven hundred and five", "2,500" or "three point one four".
    private static func group(_ words: [String]) -> Decimal? {
        if words.count == 1, words[0].first?.isNumber == true {
            return Decimal(string: words[0].replacingOccurrences(of: ",", with: ""), locale: self.locale)
        }
        guard let point = words.firstIndex(of: "point") else { return self.integer(words[...]).map { Decimal($0) } }
        guard let whole = self.integer(words[..<point]) else { return nil }
        let decimals = words[(point + 1)...].compactMap { word -> String? in
            if let value = self.small[word], value < 10 { return String(value) }
            return word.count == 1 && word.first?.isNumber == true ? word : nil
        }
        guard !decimals.isEmpty, decimals.count == words.count - point - 1, decimals.count <= 6 else { return nil }
        return Decimal(string: "\(whole).\(decimals.joined())", locale: self.locale)
    }

    private static func integer(_ words: ArraySlice<String>) -> Int? {
        guard let first = words.first else { return nil }
        if words.count == 1 { return self.small[first] ?? Int(first) }
        guard words.dropFirst().first == "hundred" else { return self.belowHundred(words) }
        guard let hundreds = self.small[first], (1...9).contains(hundreds) else { return nil }
        var rest = words.dropFirst(2)
        if rest.isEmpty { return hundreds * 100 }
        if rest.first == "and" { rest = rest.dropFirst() }
        guard let value = self.belowHundred(rest), value > 0 else { return nil }
        return hundreds * 100 + value
    }

    private static func belowHundred(_ words: ArraySlice<String>) -> Int? {
        guard let first = words.first, let last = words.last, let tens = self.small[first] else { return nil }
        if words.count == 1 { return tens }
        guard words.count == 2, tens >= 20, let units = self.small[last], (1...9).contains(units) else { return nil }
        return tens + units
    }
}
