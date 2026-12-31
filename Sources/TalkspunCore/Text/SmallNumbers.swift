import Foundation

// The cleanup model learned to write every number up to twelve in digits: "give me the small 1", "the 2 of them". Digits are
// right for times, dates, amounts and numbered things. Everywhere else this puts the words back. It also mends half numbers:
// the model joins "ninety nine" but not the words around it, so "eighteen ninety nine" would become "eighteen 99".

enum SmallNumbers {
    private static let words = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    ]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    private static let scales: Set = ["hundred", "thousand", "million", "billion"]
    private static func set(_ text: String) -> Set<String> { Set(text.split(whereSeparator: \.isWhitespace).map(String.init)) }

    private static let months = set("january february march april may june july august september october november december")
    /// "page 3", "version 2"
    private static let labels = set("""
        act appendix bus case chapter episode exercise exit figure flight floor gate grade item lane level line number option page
        part phase platform question room round row season section size slide stage step table task team terminal track type unit
        verse version volume
        """)
    private static let units = set("""
        % am pm a.m p.m a.m. p.m. o'clock percent bucks cents dollars euros pence pounds rupees yen bytes celsius centimeters centimetres cm degrees fahrenheit feet foot gb gigabytes grams hz inch inches kb kg khz kilograms
        kilometers kilometres kilos km kw liters litres mb megabytes meters metres mhz miles milligrams millimeters millimetres
        ml mm mph ms tb terabytes volts watts x
        """)
    /// "one hour" is as good as "1 hour", so these only count for larger numbers.
    private static let spans = set("days hours minutes months seconds weeks years hour minute")
    private static let clock = set("around at until till from before after by past")
    private static let days = months.union(set("""
        but if please sharp so then today tomorrow tonight yesterday monday tuesday wednesday thursday friday saturday sunday
        """))
    /// What can follow a time. "At one point" and "by one person" are not times.
    private static let afterClock = days.union(set("and because every for in instead just next not on or this when with"))
    private static let modals = set("can can't cannot could may might must should will would")
    private static let links = set("to until till by point plus minus times - –")
    private static let hours: Set = ["noon", "midnight"]

    static func restoreWords(in text: String, heard: String) -> String {
        guard text.utf8.contains(where: { $0 >= 0x30 && $0 <= 0x39 }) else { return text }
        let spoken = Set(heard.split(separator: " ").map { self.core($0) })
        var tokens = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let cores = tokens.map { self.core($0) }
        var figures = cores.indices.map { self.isFigure(at: $0, of: cores, in: tokens) }
        // "One or two minutes": what decides for one of them decides for both.
        for index in cores.indices.dropLast(2) where cores[index + 1] == "or" {
            let isPair = figures[index] || figures[index + 2]
            (figures[index], figures[index + 2]) = (isPair && !self.words.contains(cores[index + 2]), isPair && !self.words.contains(cores[index]))
        }
        for (index, core) in cores.enumerated() {
            guard core.count <= 2, let value = Int(core), tokens[index].hasPrefix(core), !spoken.contains(core) else { continue }
            let word: String
            if value < self.words.count {
                word = self.words[value]
                guard !figures[index] else { continue }
            } else {
                word = self.tens[value / 10] + " " + self.words[value % 10]
                guard self.isHalfNumber(at: index, of: cores) else { continue }
            }
            guard word.split(separator: " ").allSatisfy({ spoken.contains(String($0)) }) else { continue }
            let startsSentence = index == 0 || tokens[index - 1].last.map(".?!\n".contains) == true
            tokens[index] = (startsSentence ? word.prefix(1).uppercased() + word.dropFirst() : word) + tokens[index].dropFirst(core.count)
        }
        return tokens.joined(separator: " ")
    }

    private static func isFigure(at index: Int, of cores: [String], in tokens: [String]) -> Bool {
        // A mark after a word ends the phrase it belongs to.
        func isOpen(_ index: Int) -> Bool { tokens.indices.contains(index) && tokens[index].hasSuffix(cores[index]) }
        func isNumber(_ index: Int) -> Bool { cores.indices.contains(index) && cores[index].first?.isNumber == true }
        let before = isOpen(index - 1) ? cores[index - 1] : ""
        let after = isOpen(index) && index + 1 < cores.count ? cores[index + 1] : ""
        // Both halves of a pair look the same: "one by one", and "two by four" where the model left the first one in words.
        func isPair(_ link: String, _ other: Int) -> Bool { self.links.contains(link) && cores.indices.contains(other) && self.words.contains(cores[other]) }
        if isPair(before, index - 2) || isPair(after, index + 2) { return false }
        if before == "by" && index > 1 && cores[index - 2] == cores[index] || after == "by" && index + 2 < cores.count && cores[index + 2] == cores[index] { return false }
        // "By the gate one can see the lake." No gate has that number.
        if cores[index] == "1", self.modals.contains(after) { return false }
        if self.units.contains(after) || self.months.contains(after) || self.months.contains(before) || self.labels.contains(before) { return true }
        if self.spans.contains(after) { return cores[index] != "1" }
        if !before.isEmpty, isNumber(index - 1) || (self.links.contains(before) && isNumber(index - 2)) { return true }
        if !after.isEmpty, isNumber(index + 1) || (self.links.contains(after) && isNumber(index + 2)) { return true }
        guard self.clock.contains(before) else { return false }
        if self.links.contains(after), index + 2 < cores.count, self.hours.contains(cores[index + 2]) { return true }
        // "One" is rarely a time: "one by one", "from one to the other", "at one and the same time".
        if cores[index] == "1" { return ["at", "until", "till"].contains(before) && (after.isEmpty || self.days.contains(after)) }
        return after.isEmpty || self.afterClock.contains(after)
    }

    private static func isHalfNumber(at index: Int, of cores: [String]) -> Bool {
        func isWord(_ index: Int) -> Bool {
            guard cores.indices.contains(index), let first = cores[index].first, !first.isNumber else { return false }
            return self.scales.contains(cores[index]) || NumberWords.value(of: cores[index]) != nil
        }
        return isWord(index - 1) || isWord(index + 1) || (index > 1 && cores[index - 1] == "and" && self.scales.contains(cores[index - 2]))
    }

    private static func core(_ token: some StringProtocol) -> String {
        token.trimmingCharacters(in: CharacterSet(charactersIn: ".,?!;:…")).lowercased()
    }
}
