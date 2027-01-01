import Foundation
import NaturalLanguage

// The cleanup model only knows English. In German "er" and "um" are words, not hesitation, so other languages skip cleanup.
// The language packs mix languages and do not say which one was spoken, so this looks at the text.

enum English {
    /// Frequent words that no other language of the packs uses. "Is", "was", "will", "want" and "of" are German or Dutch too,
    /// and "meeting", "please" and "sorry" are said everywhere.
    private static let wordsList: [String] = """
        about across actually address after afternoon again against agree ahead almost already always among and another anybody
        anymore anyone anything anyway anywhere are aren't around ask asked asking avenue away backward because been before
        behind below beside besides between beyond both boulevard brought building bullet but buy call called calling can can't
        cannot check checked checking cheers choose chose coming company contract could couldn't december despite did didn't
        different does doesn't doing dollars don't done down downstairs during each early easier easy eight either eleven else
        empty enough evening every everybody everyone everything everywhere except february few fifty finished first five folder
        follow forget forgot forty forward found four friday from gave get getting give given giving going good got great hadn't
        happened happy hasn't have haven't having he'd he'll he's hear heard hello help helping here hers herself himself hours
        how however hundred i'd i'll i'm i've if inside instead into invoice isn't it it's its itself january july june just keep
        keeping kept knew know knowing known lane later least leave leaving left less let's like likely little looked looking
        looks made make making many maybe mean means meant meet message might minutes monday month months more morning most
        mostly moved much myself need needed needing needs neither never new next night nine nobody nothing november now october
        office often once only opened opening other others our ours ourselves outside paid paragraph pay paying payment people
        perhaps picked pretty probably project putting quickly quite rather reading ready really received regards remember
        report returned returning review right road running said same saturday saw say saying says scheduled second seeing seems
        seen send sending sent september several she she'd she'll she's should shouldn't showing since sixty small some somebody
        somehow someone something sometimes somewhere soon speak spoke started starting staying still stopped street such sunday
        sure take taken takes taking talk talking tell telling ten thank thanks that that's the their theirs them themselves then
        there there's these they they'd they'll they're they've thing things think thinking third thirty this those though
        thousand three through throughout thursday today together told tomorrow tonight too took toward towards tried try trying
        tuesday twelve twenty twice two unable understand unlike unless until up update updated updating upon upstairs used using
        usually very wait waiting wanted wanting wasn't we we'll we're we've wednesday went were weren't what what's whatever
        when whenever where whereas whereby wherever whether which while who who's whoever whole whom whose why with within
        without won't worked working works would wouldn't write writing written wrong yeah year years yesterday yet you you'll
        you're you've your yours yourself yourselves
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// Exact zero-allocation lookup for ASCII words up to 8 bytes (packed into UInt64) and >8 bytes (FNV-1a hash + length).
    private static let shortWords: Set<UInt64> = {
        var set = Set<UInt64>(minimumCapacity: wordsList.count)
        for w in wordsList where w.utf8.count <= 8 {
            set.insert(Self.packShort(w.utf8))
        }
        return set
    }()

    private static let longWords: Set<String> = Set(wordsList.filter { $0.utf8.count > 8 })

    private static let words: Set<String> = Set(wordsList)

    @inline(__always)
    private static func packShort<C: Collection>(_ bytes: C) -> UInt64 where C.Element == UInt8 {
        var v: UInt64 = 0
        var shift: UInt64 = 0
        for b in bytes {
            v |= UInt64(b) &<< shift
            shift += 8
        }
        return v
    }

    private static let recognizer = Recognizer()

    static func isLikely(_ text: String) -> Bool {
        // Fast single-pass UTF-8 check for ASCII text with zero heap allocations.
        var str = text
        let fast: Bool? = str.withUTF8 { bytes in
            var letters = 0, spokenCount = 0, hits = 0
            let n = bytes.count
            var i = 0
            while i < n {
                let b = bytes[i]
                if b >= 0x80 { return nil }
                let isAlpha = (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
                if isAlpha || b == 39 {
                    let start = i
                    var packed: UInt64 = 0
                    var shift: UInt64 = 0
                    while i < n {
                        let c = bytes[i]
                        if c >= 0x80 { return nil }
                        let alpha = (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
                        guard alpha || c == 39 else { break }
                        if alpha { letters += 1 }
                        let lower = (c >= 65 && c <= 90) ? c + 32 : c
                        if shift < 64 {
                            packed |= UInt64(lower) &<< shift
                            shift += 8
                        }
                        i += 1
                    }
                    spokenCount += 1
                    let len = i - start
                    if len <= 8 {
                        if self.shortWords.contains(packed) { hits += 1 }
                    } else if len <= 16 {
                        var buf = [UInt8]()
                        buf.reserveCapacity(len)
                        for k in start..<i {
                            let c = bytes[k]
                            buf.append((c >= 65 && c <= 90) ? c + 32 : c)
                        }
                        if self.longWords.contains(String(decoding: buf, as: UTF8.self)) { hits += 1 }
                    }
                } else {
                    i += 1
                }
            }
            if letters == 0 { return true }
            if hits > 0 && hits * (hits > 1 ? 7 : 4) >= spokenCount { return true }
            return false
        }
        if fast == true { return true }
        if fast == nil {
            var letters = 0, latin = 0
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                letters += 1
                if scalar.value < 0x250 || (0x1E00...0x1EFF).contains(scalar.value) { latin += 1 }
            }
            guard latin * 2 > letters else { return letters == 0 }
        }
        let spoken = text.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
        if fast == nil {
            let hits = spoken.reduce(0) { $0 + (self.words.contains($1) ? 1 : 0) }
            if hits * (hits > 1 ? 7 : 4) >= spoken.count, hits > 0 { return true }
        }
        // "Um" is a word in Portuguese, and would decide a short English text.
        let guesses = self.recognizer.guesses(for: spoken.lazy.filter { $0 != "um" && $0 != "uh" }.prefix(40).joined(separator: " "))
        guard let best = guesses.max(by: { $0.value < $1.value }), best.key != .english else { return true }
        return best.value < 0.5 || guesses[.english, default: 0] > 0.05
    }
}

/// Making a recognizer takes longer than asking it, so there is one for all texts.
private final class Recognizer: @unchecked Sendable {
    private let lock = NSLock()
    private let system = NLLanguageRecognizer()

    func guesses(for text: String) -> [NLLanguage: Double] {
        self.lock.withLock {
            self.system.reset()
            self.system.processString(text)
            return self.system.languageHypotheses(withMaximum: 5)
        }
    }
}
