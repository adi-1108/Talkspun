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
                    guard abs(length - letters.count) <= limit else { continue }
                    // Compare the given name before letting an exact surname vouch for the rest.
                    let variant = given != nil && given == GivenNames.spelling[name.parts[0]]
                    let singleVariant = variant && parts.count == 1 && name.parts.count == 1
                    if given != nil && !variant { continue }
                    let distance = Self.distance(letters[...], name.letters[...], limit: limit)
                    guard singleVariant || distance <= limit || Self.fullName(parts, matches: name.parts) else { continue }
                    if ordinary == nil { ordinary = parts.allSatisfy(EnglishWords.contains) }
                    if distance == 0 {
                        let acronym = part.count >= 2 && name.written.hasSuffix(part.uppercased())
                        // "Cloud flare" inside a sentence has a deliberate capital, "a cloud flare" does not.
                        let standalone = NSMaxRange(word) == source.length
                        let title = originalCase && (capitalized || firstCapital && (start > 0 || standalone))
                        if ordinary == true && !(parts.count > 1 && (title || acronym)) { continue }
                        guard length > 3 || parts == name.parts else { continue }
                    } else {
                        let anchored = parts.count == 2 && name.parts.count == 2
                            && zip(parts, name.parts).contains { $0 == $1 && $0.count >= 4 }
                        let sameSound = sound == name.sound
                            || letters.last == UInt8(ascii: "e") && sound.dropLast().elementsEqual(name.sound)
                            || name.letters.last == UInt8(ascii: "e") && name.sound.dropLast().elementsEqual(sound)
                        if parts.count == 1 {
                            if singleVariant {
                                // Keep possessives: an establishment or someone else's name is often intentional.
                                let stop = NSMaxRange(word)
                                guard stop == source.length || !"'’".utf16.contains(source.character(at: stop)),
                                      ordinary == false || capitalized && originalCase else { continue }
                            } else {
                                guard ordinary == false, !EnglishWords.isName(parts[0]) else { continue }
                                // For unknown spellings allow adjacent swaps and a final aspiration.
                                let swap = distance == 1 && letters.count == length && zip(letters, name.letters).filter(!=).count == 2
                                let aspiration = letters == name.letters + [UInt8(ascii: "h")] || name.letters == letters + [UInt8(ascii: "h")]
                                guard sameSound || swap || aspiration else { continue }
                            }
                        } else {
                            // Never borrow a neighbouring "a" or "in" to complete a name.
                            let split = name.parts.count == 1 && distance == 1 && sameSound && parts[0].count >= 3
                                && part.count == 2 && originalCase && firstCapital
                            guard split || parts.allSatisfy({ $0.count >= 3 }) else { continue }
                            if ordinary == true && !split && !(anchored && capitalized && originalCase) { continue }
                        }
                        if distance > 1 && !singleVariant && !sameSound && !Self.fullName(parts, matches: name.parts) { continue }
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
