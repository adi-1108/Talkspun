import Foundation
import NaturalLanguage

// The cleanup model only knows English. In German "er" and "um" are words, not hesitation, so other languages skip cleanup.
// The language packs mix languages and do not say which one was spoken, so this looks at the text.

enum English {
    /// Frequent words that no other language of the packs uses. "Is", "was", "will", "want" and "of" are German or Dutch too,
    /// and "meeting", "please" and "sorry" are said everywhere.
    private static let words = Set("""
        about after agree always and another anything are ask because been before but call can can't check could did didn't does
        doesn't don't eight eleven every everything five four friday from get give good got have having how i'd i'll i'm i've if it
        it's its just know let's make maybe mean meet monday month much my need needs nine nothing now our people probably really
        said same saturday saw send seven she should some something sunday take takes talk tell than thank that that's the their
        them then there there's these they they'll they're they've thing things think this those three through thursday today
        tomorrow tuesday twelve until up we we'll we're we've wednesday were what when where whether which while who whole why with
        without work would yeah year yesterday you you'll you're your
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static let recognizer = Recognizer()

    static func isLikely(_ text: String) -> Bool {
        var letters = 0, latin = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            if scalar.value < 0x250 || (0x1E00...0x1EFF).contains(scalar.value) { latin += 1 }
        }
        guard latin * 2 > letters else { return letters == 0 }
        let spoken = text.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
        let hits = spoken.reduce(0) { $0 + (self.words.contains($1) ? 1 : 0) }
        // The system's recognizer is reliable but takes almost a millisecond, so clear cases do not ask it.
        if hits * (hits > 1 ? 7 : 4) >= spoken.count, hits > 0 { return true }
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
