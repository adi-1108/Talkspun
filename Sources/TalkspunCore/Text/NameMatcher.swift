import Foundation
import TalkspunModel

/// A name may come back as one word or several. Compare the letters together, but only across spaces.
struct NameMatcher {
    private struct Name {
        let written: String
        let letters: [UInt8]
        let mask: UInt32
        let sound: [UInt8]
        let parts: [String]
        let partKeys: [String]
        let partConsonants: [[UInt8]]
        let given: String?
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
            let given = GivenNames.spelling[parts[0]]
            let person = parts.count > 1 || given != nil
                || GivenNames.surnames.contains(parts[0]) || EnglishWords.isName(parts[0])
            let partKeys = parts.map(Self.spellingKey)
            let partConsonants = parts.map { Self.consonants(of: $0) }
            let name = Name(written: entry.written, letters: letters, mask: Self.letterMask(letters),
                            sound: Self.sound(letters), parts: parts, partKeys: partKeys,
                            partConsonants: partConsonants, given: given, person: person)
            self.names[first, default: []].append(name)
        }
    }

    @inline(__always)
    private static func isASCIIWordChar(_ b: UInt8) -> Bool {
        (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95
    }

    @inline(__always)
    private static func isASCIIAlpha(_ b: UInt8) -> Bool {
        (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
    }

    /// Scans word ranges directly over UTF-8 for pure ASCII text, matching `Self.word` exactly without NSRegularExpression.
    private static func wordRanges(in text: String) -> (ranges: [NSRange], ascii: Bool) {
        var str = text
        let fast: [NSRange]? = str.withUTF8 { bytes in
            let n = bytes.count
            for i in 0..<n where bytes[i] >= 0x80 { return nil }
            var ranges: [NSRange] = []
            ranges.reserveCapacity(n / 5 + 1)
            var i = 0
            while i < n {
                if Self.isASCIIAlpha(bytes[i]) {
                    let start = i
                    let leftBoundary = start == 0 || !Self.isASCIIWordChar(bytes[start - 1])
                    while i < n && Self.isASCIIAlpha(bytes[i]) { i += 1 }
                    let end = i
                    let rightBoundary = end == n || !Self.isASCIIWordChar(bytes[end])
                    if leftBoundary && rightBoundary {
                        // Exclude (?!'t\b)
                        let negT = end + 1 < n && bytes[end] == 39 && (bytes[end + 1] == 116 || bytes[end + 1] == 84)
                            && (end + 2 == n || !Self.isASCIIWordChar(bytes[end + 2]))
                        if !negT { ranges.append(NSRange(location: start, length: end - start)) }
                    }
                } else {
                    i += 1
                }
            }
            return ranges
        }
        if let fast { return (fast, true) }
        return (Self.word.ranges(in: text), false)
    }

    func apply(to text: String, keeping exact: [NSRegularExpression], heard: String? = nil) -> String {
        guard !self.isEmpty else { return text }
        // There is no capitalisation evidence in an all-caps passage.
        if text.contains(where: \.isWhitespace), !text.contains(where: \.isLowercase) { return text }
        let (words, isASCII) = Self.wordRanges(in: text)
        guard !words.isEmpty else { return text }
        let source = text as NSString
        var protected = ProtectedText.vocabularyRanges(in: text)
        for regex in exact { protected += regex.ranges(in: text) }
        // Precompute per-word data once instead of re-extracting in the 3-word lookahead loop.
        var wordLower = [String](repeating: "", count: words.count)
        var wordLetters = [[UInt8]](repeating: [], count: words.count)
        var wordMask = [UInt32](repeating: 0, count: words.count)
        var wordUpper = [Bool](repeating: false, count: words.count)
        var wordProtected = [Bool](repeating: false, count: words.count)
        var gapBlank = [Bool](repeating: false, count: words.count)
        var rawBytes = text
        if isASCII {
            rawBytes.withUTF8 { bytes in
                for i in 0..<words.count {
                    let w = words[i]
                    if w.length > 40 || (!protected.isEmpty && protected.contains(where: w.overlaps)) {
                        wordProtected[i] = true
                    } else {
                        wordUpper[i] = bytes[w.location] >= 65 && bytes[w.location] <= 90
                        var low = [UInt8]()
                        low.reserveCapacity(w.length)
                        var m: UInt32 = 0
                        for k in w.location..<(w.location + w.length) {
                            let b = bytes[k]
                            let lb = (b >= 65 && b <= 90) ? b + 32 : b
                            low.append(lb)
                            if lb >= 97 && lb <= 122 { m |= 1 &<< UInt32(lb - 97) }
                        }
                        wordLetters[i] = low
                        wordMask[i] = m
                        wordLower[i] = String(decoding: low, as: UTF8.self)
                    }
                    if i > 0 {
                        let prevEnd = NSMaxRange(words[i - 1])
                        let curStart = w.location
                        if curStart > prevEnd {
                            var ok = true
                            for k in prevEnd..<curStart {
                                if bytes[k] != 32 && bytes[k] != 9 { ok = false; break }
                            }
                            gapBlank[i] = ok
                        }
                    }
                }
            }
        } else {
            for i in 0..<words.count {
                let w = words[i]
                if w.length > 40 || (!protected.isEmpty && protected.contains(where: w.overlaps)) {
                    wordProtected[i] = true
                } else {
                    let part = source.substring(with: w)
                    wordUpper[i] = part.first?.isUppercase == true
                    let ls = Self.letters(part)
                    wordLetters[i] = ls
                    wordMask[i] = Self.letterMask(ls)
                    wordLower[i] = part.lowercased()
                }
                if i > 0 {
                    let gap = NSRange(NSMaxRange(words[i - 1])..<w.location)
                    gapBlank[i] = gap.length > 0 && source.substring(with: gap).allSatisfy({ $0 == " " || $0 == "\t" })
                }
            }
        }
        var wordKeys = [String?](repeating: nil, count: words.count)
        func keyForWord(_ idx: Int) -> String {
            if let k = wordKeys[idx] { return k }
            let k = Self.spellingKey(wordLower[idx])
            wordKeys[idx] = k
            return k
        }
        var changes: [(NSRange, String)] = []
        var letters: [UInt8] = [], parts: [String] = []
        letters.reserveCapacity(48)
        parts.reserveCapacity(3)
        var index = 0
        while index < words.count {
            if wordProtected[index] { index += 1; continue }
            if wordLetters[index].count >= 2,
               let firstInit = Self.initial(wordLetters[index]), self.names[firstInit] == nil {
                index += 1; continue
            }
            let start = words[index].location
            let firstCapital = wordUpper[index]
            letters.removeAll(keepingCapacity: true)
            parts.removeAll(keepingCapacity: true)
            var curMask: UInt32 = 0
            var best: (score: Int, end: Int, written: String)?
            var tied = false, capitalized = true
            let limitEnd = min(words.count, index + 3)
            let given = GivenNames.spelling[wordLower[index]]
            let isSurnameFirst = firstCapital && GivenNames.surnames.contains(wordLower[index])
            for end in index..<limitEnd {
                if end > index && (!gapBlank[end] || wordProtected[end]) { break }
                let word = words[end]
                capitalized = capitalized && wordUpper[end]
                letters += wordLetters[end]
                curMask |= wordMask[end]
                guard let first = Self.initial(letters), let candidates = self.names[first], letters.count <= 43 else { break }
                parts.append(wordLower[end])
                // Cleanup adds opening capitals. Only use capitalisation the recognizer actually supplied.
                lazy var originalCase = heard?.contains(source.substring(with: NSRange(start..<NSMaxRange(word)))) ?? true
                lazy var sound = Self.sound(letters)
                var ordinary: Bool?
                var partOrig: String?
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
                    let variant = given != nil && given == name.given
                    if given != nil && !variant { continue }
                    let person = name.person || isSurnameFirst
                    let exactMatch = letters == name.letters
                    let distance: Int
                    if exactMatch {
                        distance = 0
                    } else if person {
                        // Reject non-matching people BEFORE computing edit distance or dictionary lookup.
                        guard Self.samePerson(parts, startIndex: index, keyForWord: keyForWord, name: name, variant: variant)
                            || Self.vouched(parts, name: name) else { continue }
                        distance = Self.distance(letters[...], name.letters[...], limit: limit)
                    } else {
                        // Exact bitmask lower bound on edit distance: rejects >95% of non-matches in 3 instructions.
                        let maskLB = max((curMask & ~name.mask).nonzeroBitCount, (name.mask & ~curMask).nonzeroBitCount)
                        if maskLB > limit { continue }
                        distance = Self.distance(letters[...], name.letters[...], limit: limit)
                        if distance > limit { continue }
                    }
                    if ordinary == nil { ordinary = parts.allSatisfy(EnglishWords.contains) }
                    if distance == 0 {
                        let p = partOrig ?? { let s = source.substring(with: word); partOrig = s; return s }()
                        let acronym = p.count >= 2 && name.written.hasSuffix(p.uppercased())
                        // "Cloud flare" inside a sentence has a deliberate capital, "a cloud flare" does not.
                        let standalone = NSMaxRange(word) == source.length
                        let title = originalCase && (capitalized || firstCapital && (start > 0 || standalone))
                        if ordinary == true && !(parts.count > 1 && (title || acronym)) { continue }
                        guard length > 3 || parts == name.parts else { continue }
                    } else if person {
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
                                && wordLower[end].count == 2 && originalCase && firstCapital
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
            let heardWord = source.substring(with: range)
            if heardWord != best.written && Negation.isKept(from: heardWord, in: best.written) { changes.append((range, best.written)) }
            index = best.end + 1
        }
        guard !changes.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for (range, written) in changes.reversed() { result.replaceCharacters(in: range, with: written) }
        return result as String
    }

    private static func letterMask(_ letters: [UInt8]) -> UInt32 {
        var m: UInt32 = 0
        for b in letters where b >= 97 && b <= 122 { m |= 1 &<< UInt32(b - 97) }
        return m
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

    private static func samePerson(_ heard: [String], startIndex: Int, keyForWord: (Int) -> String,
                                   name: Name, variant: Bool) -> Bool {
        let saved = name.parts
        if heard.count == 1 && saved.count == 2 {
            // The recognizer can join the two spellings. Keep the boundary at the given name.
            let first = heard[0].prefix(saved[0].count)
            let second = heard[0].dropFirst(first.count)
            guard !second.isEmpty else { return false }
            let h0 = String(first), h1 = String(second)
            let ok0 = h0 == saved[0] || Self.spellingKey(h0) == name.partKeys[0]
            guard ok0 else { return false }
            if h1 == saved[1] || (h1 == "nayar" && saved[1] == "nair") || (h1 == "nair" && saved[1] == "nayar") { return true }
            return Self.spellingKey(h1) == name.partKeys[1]
        }
        guard heard.count == saved.count else { return false }
        for i in 0..<heard.count {
            if heard[i] == saved[i] || (i == 0 && variant) { continue }
            if (heard[i] == "nayar" && saved[i] == "nair") || (heard[i] == "nair" && saved[i] == "nayar") { continue }
            if keyForWord(startIndex + i) != name.partKeys[i] { return false }
        }
        return true
    }

    private static func consonants(of word: String) -> [UInt8] {
        self.sound(self.letters(word)).filter { $0 != UInt8(ascii: "a") }
    }

    /// "Cavari Nair" is Kaveri Nair: one half is exact, and the other is long and nobody's name. Kavitha Nair and Arjun
    /// Naik are other people, and so are Nitesh and Nilesh Patel: every consonant has to agree.
    private static func vouched(_ heard: [String], name: Name) -> Bool {
        let saved = name.parts
        guard heard.count == 2, saved.count == 2 else { return false }
        let anchor: Int
        if heard[0] == saved[0] && heard[0].count >= 4 { anchor = 0 }
        else if heard[1] == saved[1] && heard[1].count >= 4 { anchor = 1 }
        else { return false }
        let otherIdx = 1 - anchor
        let part = heard[otherIdx], other = saved[otherIdx]
        guard other.count >= 6, part.count >= 5, GivenNames.spelling[part] == nil, !GivenNames.surnames.contains(part),
              !EnglishWords.contains(part), !EnglishWords.isName(part) else { return false }
        let b = name.partConsonants[otherIdx]
        guard b.count >= 3 else { return false }
        let a = Self.consonants(of: part)
        return a.count >= 3 && a == b
    }

    @inline(__always)
    private static func isASCIIVowel(_ b: UInt8) -> Bool {
        b == 97 || b == 101 || b == 105 || b == 111 || b == 117
    }

    /// Preserve vowel positions, even for a name absent from both dictionaries.
    private static func spellingKey(_ word: String) -> String {
        let bytes = Self.letters(word)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let b = bytes[i]
            let next: UInt8 = i + 1 < n ? bytes[i + 1] : 0
            let prev: UInt8 = i > 0 ? bytes[i - 1] : 0
            if b == next { continue }
            switch b {
            case 112 where next == 104: out.append(102) // ph -> f
            case 104 where prev == 98 || prev == 100 || prev == 103 || prev == 107 || prev == 112 || prev == 116: continue // [bdgkpt]h
            case 104 where prev == 101 && next == 116: continue // eht
            case 104 where next == 0 && Self.isASCIIVowel(prev): continue // [aeiou]h$
            case 99 where next != 101 && next != 105 && next != 104: out.append(107) // c -> k
            case 101 where prev == 101: out.append(105) // ee -> i
            case 111 where prev == 111: out.append(117) // oo -> u
            // A lone vowel in Kulkarny, but part of a vowel pair in Ray.
            case 121 where !Self.isASCIIVowel(prev) && !Self.isASCIIVowel(next): out.append(105)
            case 101 where next == 0 && out.count >= 3 && !Self.isASCIIVowel(out[out.count - 1]): continue
            default: out.append(b)
            }
        }
        return String(decoding: out, as: UTF8.self)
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

    /// Edit distance, including adjacent swaps, up to four edits. Uses prefix/suffix trimming and stack-allocated banded DP.
    private static func distance(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>, limit: Int) -> Int {
        var aStart = a.startIndex, aEnd = a.endIndex
        var bStart = b.startIndex, bEnd = b.endIndex
        while aStart < aEnd && bStart < bEnd && a[aStart] == b[bStart] { aStart += 1; bStart += 1 }
        while aEnd > aStart && bEnd > bStart && a[aEnd - 1] == b[bEnd - 1] { aEnd -= 1; bEnd -= 1 }
        let m = aEnd - aStart, n = bEnd - bStart
        if m == 0 || n == 0 { return m + n }
        if limit == 0 || abs(m - n) > limit { return limit + 1 }
        if m == 2 && n == 2 && a[aStart] == b[bStart + 1] && a[aStart + 1] == b[bStart] { return 1 }
        if limit == 1 {
            // Fast O(m) check for distance == 1 without DP table.
            if m == n {
                var diffs = 0
                for k in 0..<m {
                    if a[aStart + k] != b[bStart + k] {
                        diffs += 1
                        if diffs > 1 { return 2 }
                    }
                }
                return diffs
            }
            // |m - n| == 1: after prefix+suffix trim, one side is empty if distance == 1, which was handled above.
            return 2
        }
        let inf = limit + 1
        return withUnsafeTemporaryAllocation(of: Int.self, capacity: (n + 1) * 3) { buf in
            let stride = n + 1
            var prev2 = 0, prev1 = stride, curr = stride * 2
            for j in 0...n { buf[prev1 + j] = j }
            for i in 1...m {
                let lo = max(1, i - limit), hi = min(n, i + limit)
                if lo > 1 { buf[curr + lo - 1] = inf }
                buf[curr] = i
                var rowMin = inf
                let ai = a[aStart + i - 1]
                for j in lo...hi {
                    let bj = b[bStart + j - 1]
                    let cost = ai == bj ? 0 : 1
                    var best = buf[prev1 + j - 1] + cost
                    let del = (j <= i - 1 + limit ? buf[prev1 + j] : inf) + 1
                    let ins = buf[curr + j - 1] + 1
                    if del < best { best = del }
                    if ins < best { best = ins }
                    if i > 1 && j > 1 && ai == b[bStart + j - 2] && a[aStart + i - 2] == bj {
                        let trans = buf[prev2 + j - 2] + 1
                        if trans < best { best = trans }
                    }
                    buf[curr + j] = best
                    if best < rowMin { rowMin = best }
                }
                if hi < n { buf[curr + hi + 1] = inf }
                if rowMin > limit { return inf }
                let tmp = prev2; prev2 = prev1; prev1 = curr; curr = tmp
            }
            return buf[prev1 + n]
        }
    }
}
