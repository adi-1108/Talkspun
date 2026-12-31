import Foundation
import TalkspunModel

/// A name may come back as one word or several. Compare the letters together, but only across spaces.
struct NameMatcher {
    private struct Name {
        let written: String
        let letters: [UInt8]
        let sound: [UInt8]
        let parts: [String]
        let person: Bool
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
            let person = parts.count > 1 || GivenNames.spelling[parts[0]] != nil
                || GivenNames.surnames.contains(parts[0]) || EnglishWords.isName(parts[0])
            let name = Name(written: entry.written, letters: letters, sound: Self.sound(letters), parts: parts, person: person)
            self.names[first, default: []].append(name)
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
                lazy var given = GivenNames.spelling[parts[0]]
                lazy var firstCapital = source.substring(with: words[index]).first?.isUppercase == true
                for name in candidates {
                    let length = name.letters.count
                    // A matching initial sound can cost a letter change of its own.
                    let changedInitial = letters.first != name.letters.first
                    let limit: Int
                    if changedInitial && length >= 7 && given != nil { limit = 4 }
                    else if length >= 10 || (length >= 6 && changedInitial) { limit = 3 }
                    else if length >= 6 || length == 5 && changedInitial { limit = 2 }
                    else if length == 4 && letters.count == 5 && letters.last == letters.dropLast().last { limit = 1 }
                    else { limit = length == 5 ? 1 : 0 }
                    guard abs(length - letters.count) <= (name.person ? max(2, limit) : limit) else { continue }
                    // Compare the given name before letting an exact surname vouch for the rest.
                    let variant = given != nil && given == GivenNames.spelling[name.parts[0]]
                    if given != nil && !variant { continue }
                    let distance = Self.distance(letters[...], name.letters[...], limit: limit)
                    let person = name.person || firstCapital && GivenNames.surnames.contains(parts[0])
                    if !person && distance > limit { continue }
                    if ordinary == nil { ordinary = parts.allSatisfy(EnglishWords.contains) }
                    if distance == 0 {
                        let acronym = part.count >= 2 && name.written.hasSuffix(part.uppercased())
                        // "Cloud flare" inside a sentence has a deliberate capital, "a cloud flare" does not.
                        let standalone = NSMaxRange(word) == source.length
                        let title = originalCase && (capitalized || firstCapital && (start > 0 || standalone))
                        if ordinary == true && !(parts.count > 1 && (title || acronym)) { continue }
                        guard length > 3 || parts == name.parts else { continue }
                    } else if person {
                        // A small edit distance can't excuse a vowel change. Only an exact other half of a full name can.
                        guard Self.samePerson(parts, name.parts, variant: variant) || Self.vouched(parts, name.parts) else { continue }
                        if parts.count == 1 {
                            guard variant || ordinary == false else { continue }
                            let stop = NSMaxRange(word)
                            guard stop == source.length || !"'’".utf16.contains(source.character(at: stop)) else { continue }
                        }
                        guard ordinary == false || capitalized && originalCase else { continue }
                    } else {
                        let sameSound = sound == name.sound
                            || letters.last == UInt8(ascii: "e") && sound.dropLast().elementsEqual(name.sound)
                            || name.letters.last == UInt8(ascii: "e") && name.sound.dropLast().elementsEqual(sound)
                        if parts.count == 1 {
                            guard ordinary == false, !EnglishWords.isName(parts[0]) else { continue }
                            let swap = distance == 1 && letters.count == length && zip(letters, name.letters).filter(!=).count == 2
                            let aspiration = letters == name.letters + [UInt8(ascii: "h")] || name.letters == letters + [UInt8(ascii: "h")]
                            guard sameSound || swap || aspiration else { continue }
                        } else {
                            // Never borrow a neighbouring "a" or "in" to complete a name.
                            let split = name.parts.count == 1 && distance == 1 && sameSound && parts[0].count >= 3
                                && part.count == 2 && originalCase && firstCapital
                            guard split || parts.allSatisfy({ $0.count >= 3 }) else { continue }
                            if ordinary == true && !split { continue }
                        }
                        if distance > 1 && !sameSound { continue }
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
        if letters.starts(with: "ee".utf8) { return UInt8(ascii: "i") }
        return self.consonant(first, before: letters.dropFirst().first)
    }

    private static func consonant(_ letter: UInt8, before next: UInt8?) -> UInt8 {
        switch letter {
        case UInt8(ascii: "c"): return next == UInt8(ascii: "e") || next == UInt8(ascii: "i") ? UInt8(ascii: "s") : UInt8(ascii: "k")
        case UInt8(ascii: "z"): return UInt8(ascii: "s")
        case UInt8(ascii: "p") where next == UInt8(ascii: "h"): return UInt8(ascii: "f")
        default: return letter
        }
    }

    private static func samePerson(_ heard: [String], _ saved: [String], variant: Bool) -> Bool {
        if heard.count == 1 && saved.count == 2 {
            // The recognizer can join the two spellings. Keep the boundary at the given name.
            let first = heard[0].prefix(saved[0].count)
            return samePerson([String(first), String(heard[0].dropFirst(first.count))], saved, variant: false)
        }
        guard heard.count == saved.count else { return false }
        return heard.indices.allSatisfy { i in
            if heard[i] == saved[i] || i == 0 && variant { return true }
            if (heard[i] == "nayar" && saved[i] == "nair") || (heard[i] == "nair" && saved[i] == "nayar") { return true }
            return spellingKey(heard[i]) == spellingKey(saved[i])
        }
    }

    /// "Cavari Nair" is Kaveri Nair: one half is exact, and the other is long and nobody's name. Kavitha Nair and Arjun
    /// Naik are other people, and so are Nitesh and Nilesh Patel: every consonant has to agree.
    private static func vouched(_ heard: [String], _ saved: [String]) -> Bool {
        guard heard.count == 2, saved.count == 2,
              let anchor = (0...1).first(where: { heard[$0] == saved[$0] && heard[$0].count >= 4 }) else { return false }
        let part = heard[1 - anchor], other = saved[1 - anchor]
        guard other.count >= 6, part.count >= 5, GivenNames.spelling[part] == nil, !GivenNames.surnames.contains(part),
              !EnglishWords.contains(part), !EnglishWords.isName(part) else { return false }
        func consonants(_ word: String) -> [UInt8] { self.sound(self.letters(word)).filter { $0 != UInt8(ascii: "a") } }
        let a = consonants(part), b = consonants(other)
        return min(a.count, b.count) >= 3 && a == b
    }

    /// Preserve vowel positions, even for a name absent from both dictionaries.
    private static func spellingKey(_ word: String) -> String {
        let spelling = Array(String(decoding: letters(word), as: UTF8.self))
        var key = ""
        for (i, letter) in spelling.enumerated() {
            let next = spelling.indices.contains(i + 1) ? spelling[i + 1] : nil
            let previous = i > 0 ? spelling[i - 1] : nil
            if letter == next { continue }
            switch letter {
            case "p" where next == "h": key.append("f")
            case "h" where previous.map({ "bdgkpt".contains($0) }) == true: continue
            case "h" where previous == "e" && next == "t": continue
            case "h" where next == nil && previous.map({ "aeiou".contains($0) }) == true: continue
            case "c" where next != "e" && next != "i" && next != "h": key.append("k")
            case "e" where previous == "e": key.append("i")
            case "o" where previous == "o": key.append("u")
            // A lone vowel in Kulkarny, but part of a vowel pair in Ray.
            case "y" where ![previous, next].compactMap({ $0 }).contains(where: { "aeiou".contains($0) }): key.append("i")
            case "e" where next == nil && key.count >= 3 && key.last.map({ !"aeiou".contains($0) }) == true: continue
            default: key.append(letter)
            }
        }
        return key
    }

    /// Variant vowels, doubled letters and aspirated consonants are common in transcribed names.
    /// This key can confirm a near spelling, never choose a name by itself.
    private static func sound(_ letters: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for (index, letter) in letters.enumerated() {
            let following = letters.dropFirst(index + 1).first
            // An internal aspiration can vary (Harshitha), but a final h distinguishes names.
            if letter == UInt8(ascii: "h"), index > 0, following != nil { continue }
            // An unstressed "er" or "or" often comes back as "a".
            if letter == UInt8(ascii: "r"), index > 0, "eo".utf8.contains(letters[index - 1]),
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
