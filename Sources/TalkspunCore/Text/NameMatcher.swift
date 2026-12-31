import Foundation
import TalkspunModel

/// A name may come back as one word or several. Compare the letters together, but only across spaces.
struct NameMatcher {
    private struct Name {
        let written: String
        let letters: [UInt8]
        let sound: [UInt8]
    }

    private static let word = NSRegularExpression.fixed(#"\b[\p{Latin}\p{M}]+\b"#)
    private static let spelling = NSRegularExpression.fixed(#"^[\p{Latin}\p{M}]+(?:[ '’-][\p{Latin}\p{M}]+){0,2}$"#)
    private var names: [UInt8: [Name]] = [:]
    var isEmpty: Bool { self.names.isEmpty }

    init(_ entries: [VocabularyEntry]) {
        for entry in entries where !entry.caseSensitive && entry.written.utf8.count <= 64 {
            guard Self.spelling.matches(entry.written).count == 1 else { continue }
            let letters = Self.letters(entry.written.filter(\.isLetter))
            guard let first = Self.initial(letters), letters.count <= 40 else { continue }
            self.names[first, default: []].append(Name(written: entry.written, letters: letters, sound: Self.sound(letters)))
        }
    }

    func apply(to text: String, keeping exact: [NSRegularExpression]) -> String {
        guard !self.isEmpty else { return text }
        let source = text as NSString
        let protected = ProtectedText.vocabularyRanges(in: text) + exact.flatMap { $0.ranges(in: text) }
        let words = Self.word.ranges(in: text)
        var changes: [(NSRange, String)] = []
        var index = 0
        while index < words.count {
            let start = words[index].location
            var letters: [UInt8] = [], parts: [String] = []
            var best: (score: Int, end: Int, written: String)?
            var tied = false
            for end in index..<min(words.count, index + 3) {
                let word = words[end]
                if end > index {
                    let gap = NSRange(NSMaxRange(words[end - 1])..<word.location)
                    guard gap.length > 0, source.substring(with: gap).allSatisfy({ $0 == " " || $0 == "\t" }) else { break }
                }
                guard word.length <= 40, !protected.contains(where: word.overlaps) else { break }
                let part = source.substring(with: word)
                letters += Self.letters(part)
                guard let first = Self.initial(letters), let candidates = self.names[first], letters.count <= 43 else { break }
                parts.append(part.lowercased())
                var sound: [UInt8]?
                var ordinary: Bool?
                for name in candidates {
                    let length = name.letters.count
                    let limit = length >= 10 ? 3 : length >= 6 ? 2 : length >= 5 ? 1 : 0
                    guard abs(length - letters.count) <= limit else { continue }
                    let distance = Self.distance(letters[...], name.letters[...], limit: limit)
                    guard distance <= limit else { continue }
                    if distance == 0 {
                        // "We are" is weak evidence for Weare, as is "may" for May.
                        if parts.count > 1, length < 7, parts.joined(separator: " ") != name.written.lowercased(),
                           parts.allSatisfy(EnglishWords.contains) { continue }
                        if parts.count == 1, part.first?.isLowercase == true, parts[0] == name.written.lowercased(),
                           EnglishWords.hasLowercaseEntry(parts[0]) { continue }
                        guard length > 3 || parts.joined(separator: " ") == name.written.lowercased() else { continue }
                    } else {
                        if distance > 1 {
                            if sound == nil { sound = Self.sound(letters) }
                            guard sound == name.sound else { continue }
                        }
                        // Never consume a neighbouring "a", "in", etc. just to get a little closer.
                        guard parts.count == 1 || parts.allSatisfy({ $0.utf8.count >= 3 }) else { continue }
                        if ordinary == nil { ordinary = parts.allSatisfy(EnglishWords.contains) }
                        guard ordinary == false else { continue }
                    }
                    let score = distance == 0 ? -length : distance
                    if let previous = best, previous.score <= score {
                        if score == previous.score, previous.written != name.written { tied = true }
                        continue
                    }
                    best = (score, end, name.written)
                    tied = false
                }
            }
            guard let best, !tied else { index += 1; continue }
            let range = NSRange(start..<NSMaxRange(words[best.end]))
            if source.substring(with: range) != best.written { changes.append((range, best.written)) }
            index = best.end + 1
        }
        guard !changes.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for (range, written) in changes.reversed() { result.replaceCharacters(in: range, with: written) }
        let answer = result as String
        return Negation.isKept(from: text, in: answer) && ProtectedText.isKept(from: text, in: answer) ? answer : text
    }

    private static func letters(_ word: String) -> [UInt8] {
        if word.utf8.allSatisfy({ $0 < 128 }) { return Array(word.lowercased().utf8) }
        return Array(word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).utf8)
    }

    private static func initial(_ letters: [UInt8]) -> UInt8? {
        letters.starts(with: "ph".utf8) ? UInt8(ascii: "f") : letters.first
    }

    /// Variant vowels, doubled letters and aspirated consonants are common in transcribed names.
    /// This key can confirm a near spelling, never choose a name by itself.
    private static func sound(_ letters: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for letter in letters {
            let vowel = UInt8(ascii: "a")
            let next = "aeiouy".utf8.contains(letter) ? vowel : letter
            if next == UInt8(ascii: "h"), let last = result.last, last != vowel {
                if last == UInt8(ascii: "p") { result[result.count - 1] = UInt8(ascii: "f") }
                continue
            }
            if result.last != next { result.append(next) }
        }
        return result
    }

    /// Edit distance, including adjacent swaps, up to three edits. Skip the common prefix without allocating a table.
    private static func distance(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>, limit: Int) -> Int {
        var a = a, b = b
        while let first = a.first, first == b.first { a = a.dropFirst(); b = b.dropFirst() }
        if a.isEmpty || b.isEmpty { return a.count + b.count }
        if limit == 0 || abs(a.count - b.count) > limit { return limit + 1 }
        if a.count > 1, b.count > 1, a.first == b.dropFirst().first, b.first == a.dropFirst().first,
           a.dropFirst(2).elementsEqual(b.dropFirst(2)) { return 1 }
        let changed = self.distance(a.dropFirst(), b.dropFirst(), limit: limit - 1)
        if changed == 0 { return 1 }
        return 1 + min(changed, self.distance(a.dropFirst(), b, limit: limit - 1), self.distance(a, b.dropFirst(), limit: limit - 1))
    }
}

/// macOS ships a sorted dictionary. Map it on the first near miss and look up just those words.
/// If it is unavailable, require the letters to agree exactly.
private enum EnglishWords {
    private static let words = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"), options: .alwaysMapped)

    static func contains(_ word: String) -> Bool {
        if self.lookup(word) { return true }
        for suffix in ["s", "es", "ed", "ing"] where word.hasSuffix(suffix) {
            let stem = String(word.dropLast(suffix.count))
            if self.lookup(stem) || self.lookup(stem + "e") { return true }
        }
        return false
    }

    static func hasLowercaseEntry(_ word: String) -> Bool { self.lookup(word, lowercaseOnly: true) }

    private static func lookup(_ word: String, lowercaseOnly: Bool = false) -> Bool {
        guard let words, !words.isEmpty else { return true }
        return words.withUnsafeBytes { bytes in
            let lines = bytes.bindMemory(to: CChar.self)
            let length = word.utf8.count
            return word.withCString { key in
                var low = 0, high = lines.count
                while low < high {
                    var start = (low + high) / 2
                    while start > low, lines[start - 1] != 10 { start -= 1 }
                    var end = start
                    while end < high, lines[end] != 10 { end += 1 }
                    let order = strncasecmp(lines.baseAddress! + start, key, min(length, end - start))
                    if order == 0, length == end - start {
                        if !lowercaseOnly || lines[start] == key[0] { return true }
                        // "May" comes just before "may".
                        low = end + 1
                        continue
                    }
                    if order < 0 || (order == 0 && end - start < length) { low = end + 1 } else { high = start }
                }
                return false
            }
        }
    }
}
