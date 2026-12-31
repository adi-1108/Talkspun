import Foundation
import TalkspunModel

/// A name may come back as one word or several. Compare the letters together, but only across spaces.
struct NameMatcher {
    private struct Name {
        let written: String
        let letters: [UInt8]
        let sound: [UInt8]
        let parts: [String]
    }

    private static let word = NSRegularExpression.fixed(#"\b[\p{Latin}\p{M}]+\b(?!['’]t\b)"#)
    private static let spelling = NSRegularExpression.fixed(#"^[\p{Latin}\p{M}]+(?:[ '’-][\p{Latin}\p{M}]+){0,2}$"#)
    private var names: [UInt8: [Name]] = [:]
    var isEmpty: Bool { self.names.isEmpty }

    init(_ entries: [VocabularyEntry]) {
        for entry in entries where !entry.caseSensitive && entry.written.utf8.count <= 64 {
            guard Self.spelling.matches(entry.written).count == 1 else { continue }
            let letters = Self.letters(entry.written.filter(\.isLetter))
            guard let first = Self.initial(letters), letters.count <= 40 else { continue }
            let parts = entry.written.lowercased().components(separatedBy: " ")
            guard entry.isNameCandidate else { continue }
            self.names[first, default: []].append(Name(written: entry.written, letters: letters, sound: Self.sound(letters), parts: parts))
        }
    }

    func apply(to text: String, keeping exact: [NSRegularExpression], heard: String? = nil) -> String {
        guard !self.isEmpty else { return text }
        // There is no capitalisation evidence in an all-caps passage.
        if text.contains(where: \.isWhitespace), !text.contains(where: \.isLowercase) { return text }
        let source = text as NSString
        let protected = ProtectedText.vocabularyRanges(in: text) + exact.flatMap { $0.ranges(in: text) }
        let words = Self.word.ranges(in: text)
        var changes: [(NSRange, String)] = []
        var index = 0
        while index < words.count {
            let start = words[index].location
            var letters: [UInt8] = [], parts: [String] = []
            var best: (score: Int, end: Int, written: String)?
            var tied = false, capitalized = true
            for end in index..<min(words.count, index + 3) {
                let word = words[end]
                if end > index {
                    let gap = NSRange(NSMaxRange(words[end - 1])..<word.location)
                    guard gap.length > 0, source.substring(with: gap).allSatisfy({ $0 == " " || $0 == "\t" }) else { break }
                }
                guard word.length <= 40, !protected.contains(where: word.overlaps) else { break }
                let part = source.substring(with: word)
                capitalized = capitalized && part.first?.isUppercase == true
                letters += Self.letters(part)
                guard let first = Self.initial(letters), let candidates = self.names[first], letters.count <= 43 else { break }
                parts.append(part.lowercased())
                // Cleanup adds opening capitals. Only use capitalisation the recognizer actually supplied.
                lazy var originalCase = heard?.contains(source.substring(with: NSRange(start..<NSMaxRange(word)))) ?? true
                lazy var sound = Self.sound(letters)
                var ordinary: Bool?
                lazy var knownName = parts.count == 1 && EnglishWords.isName(parts[0])
                for name in candidates {
                    let length = name.letters.count
                    // A matching initial sound can cost a letter change of its own.
                    let changedInitial = letters.first != name.letters.first
                    let limit: Int
                    if changedInitial && length >= 7 && knownName { limit = 4 }
                    else if length >= 10 || (length >= 6 && changedInitial) { limit = 3 }
                    else { limit = length >= 6 ? 2 : length >= 5 ? 1 : 0 }
                    guard abs(length - letters.count) <= limit else { continue }
                    let distance = Self.distance(letters[...], name.letters[...], limit: limit)
                    guard distance <= limit || Self.fullName(parts, matches: name.parts) else { continue }
                    if ordinary == nil { ordinary = parts.allSatisfy(EnglishWords.contains) }
                    if distance == 0 {
                        let acronym = part.count >= 2 && name.written.hasSuffix(part.uppercased())
                        if ordinary == true && !(parts.count > 1 && (capitalized && originalCase || acronym)) { continue }
                        guard length > 3 || parts == name.parts else { continue }
                    } else {
                        let anchored = parts.count == 2 && name.parts.count == 2
                            && zip(parts, name.parts).contains { $0 == $1 && $0.count >= 4 }
                        let sameSound = sound == name.sound
                            || letters.last == UInt8(ascii: "e") && sound.dropLast().elementsEqual(name.sound)
                            || name.letters.last == UInt8(ascii: "e") && name.sound.dropLast().elementsEqual(sound)
                        if parts.count == 1 {
                            guard sameSound, ordinary == false || knownName && capitalized && originalCase else { continue }
                            // A different name can have the same sound key. Keep its vowel and consonant evidence.
                            if knownName || capitalized && originalCase {
                                if knownName {
                                    guard name.parts.count == 1, EnglishWords.isName(name.parts[0]),
                                          Self.ending(letters) == Self.ending(name.letters) else { continue }
                                }
                                if (knownName || distance > 1) && Self.firstVowel(letters) != Self.firstVowel(name.letters) { continue }
                                if distance == 1 && letters.count > length {
                                    let removed = letters[zip(letters, name.letters).prefix(while: ==).count]
                                    guard "aeiouy".utf8.contains(removed) || !knownName && removed == UInt8(ascii: "h") else { continue }
                                }
                            }
                        } else {
                            // Never borrow a neighbouring "a" or "in" to complete a name.
                            let split = name.parts.count == 1 && distance == 1 && sameSound && parts[0].count >= 3
                                && part.count == 2 && originalCase && source.substring(with: words[index]).first?.isUppercase == true
                            guard split || parts.allSatisfy({ $0.count >= 3 }) else { continue }
                            if ordinary == true && !split && !(anchored && capitalized && originalCase) { continue }
                        }
                        if distance > 1 && !sameSound && !Self.fullName(parts, matches: name.parts) { continue }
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
            let heard = source.substring(with: range)
            if heard != best.written && Negation.isKept(from: heard, in: best.written) { changes.append((range, best.written)) }
            index = best.end + 1
        }
        guard !changes.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for (range, written) in changes.reversed() { result.replaceCharacters(in: range, with: written) }
        return result as String
    }

    private static func letters(_ word: String) -> [UInt8] {
        if word.utf8.allSatisfy({ $0 < 128 }) { return Array(word.lowercased().utf8) }
        return Array(word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).utf8)
    }

    private static func initial(_ letters: [UInt8]) -> UInt8? {
        guard let first = letters.first else { return nil }
        return self.consonant(first, before: letters.dropFirst().first)
    }

    private static func firstVowel(_ letters: [UInt8]) -> UInt8? {
        letters.first { "aeiouy".utf8.contains($0) }
    }

    /// A trailing e after one consonant may be silent, as in Catherine, but not in Julie or Danielle.
    private static func ending(_ letters: [UInt8]) -> UInt8? {
        guard letters.count > 3, letters.last == UInt8(ascii: "e") else { return letters.last }
        let previous = letters[letters.count - 2]
        return "aeiouy".utf8.contains(previous) || letters[letters.count - 3] == previous ? letters.last : previous
    }

    private static func consonant(_ letter: UInt8, before next: UInt8?) -> UInt8 {
        switch letter {
        case UInt8(ascii: "c"): return next == UInt8(ascii: "e") || next == UInt8(ascii: "i") ? UInt8(ascii: "s") : UInt8(ascii: "k")
        case UInt8(ascii: "z"): return UInt8(ascii: "s")
        case UInt8(ascii: "p") where next == UInt8(ascii: "h"): return UInt8(ascii: "f")
        default: return letter
        }
    }

    /// One exact half of a full name can vouch for a less certain spelling of the other half.
    private static func fullName(_ heard: [String], matches written: [String]) -> Bool {
        guard heard.count == 2, written.count == 2,
              let anchor = (0...1).first(where: { heard[$0] == written[$0] && heard[$0].count >= 4 }) else { return false }
        let other = 1 - anchor
        guard written[other].count >= 6, heard[other].count >= 5, !EnglishWords.contains(heard[other]) else { return false }
        func key(_ part: String) -> [UInt8] { self.sound(self.letters(part)).filter { $0 != UInt8(ascii: "a") } }
        let a = key(heard[other]), b = key(written[other])
        return min(a.count, b.count) >= 3 && a.first == b.first && self.distance(a[...], b[...], limit: 1) <= 1
    }

    /// Variant vowels, doubled letters and aspirated consonants are common in transcribed names.
    /// This key can confirm a near spelling, never choose a name by itself.
    private static func sound(_ letters: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for (index, letter) in letters.enumerated() {
            let following = letters.dropFirst(index + 1).first
            // An internal aspiration can vary (Harshitha), but a final h distinguishes names.
            if letter == UInt8(ascii: "h"), index > 0, following != nil { continue }
            // An unstressed "er" often comes back as "a".
            if letter == UInt8(ascii: "r"), index > 0, letters[index - 1] == UInt8(ascii: "e"),
               let following, !"aeiouy".utf8.contains(following) { continue }
            if "aeiouy".utf8.contains(letter), following == UInt8(ascii: "r"), index + 3 < letters.count,
               index > 1, !"aeiouy".utf8.contains(letters[index - 1]),
               "aeiouy".utf8.contains(letters[index + 2]) { continue }
            let consonant = index > 0 && letter == UInt8(ascii: "v") ? UInt8(ascii: "f") : self.consonant(letter, before: following)
            let next = "aeiouy".utf8.contains(letter) ? UInt8(ascii: "a") : consonant
            if result.last != next { result.append(next) }
        }
        return result
    }

    /// Edit distance, including adjacent swaps, up to four edits. Skip the common prefix without allocating a table.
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
