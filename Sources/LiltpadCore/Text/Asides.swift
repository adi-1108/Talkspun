import Foundation

// Takes out "you know" and "I mean" where people say them while they think. The speech model marks these with commas:
// "it's, you know, inexpensive". Without the commas they are ordinary words: "do you know them", "that's what I mean".

enum Asides {
    private static let sentenceEnds: Set<Character> = [".", "?", "!", "…"]
    /// Words that can stand between the start of a sentence and an aside: "But you know, it works".
    private static let openers: Set = ["and", "but", "so", "well", "yeah", "yes", "or", "then", "oh", "okay", "ok"]
    /// After these no comma stays behind: "just to, you know, heat it" becomes "just to heat it".
    private static let unfinished = Set("""
        a about an and are as at be because but by for from he i if in instead into is just like my of on or our she so that the
        their then they this to very was we were when where with your
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// "I mean" goes only in front of a full sentence. Before anything else it can be a correction: "on Monday. I mean, Tuesday."
    private static let subjects = Set("""
        he he's i i'd i'll i'm i've if it it's she she's that that's there there's they they'd they'll they're they've this we we'd we'll
        we're we've who you you're
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func remove(from text: String) -> String {
        guard text.mentions("you know") || text.mentions("i mean") else { return text }
        var words = text.split(separator: " ").map(String.init)
        var index = 0
        while index + 1 < words.count {
            guard self.isAside(at: index, in: words) else { index += 1; continue }
            // "You know, I mean, how young can they start?"
            if words.dropFirst(index + 1).prefix(3).map({ $0.lowercased() }) == ["know,", "i", "mean,"] { words.removeSubrange((index + 2)...(index + 3)) }
            self.remove(at: index, from: &words)
        }
        return words.joined(separator: " ")
    }

    private static func isAside(at index: Int, in words: [String]) -> Bool {
        let phrase = words[index].lowercased() + " " + words[index + 1].dropLast().lowercased()
        guard phrase == "you know" || phrase == "i mean", let mark = words[index + 1].last else { return false }
        let followsComma = index > 0 && words[index - 1].hasSuffix(",")
        var start = index
        while start > 0, self.openers.contains(words[start - 1].lowercased()) { start -= 1 }
        let startsClause = self.startsSentence(start, in: words) || (start < index && words[start - 1].hasSuffix(","))
        if phrase == "i mean" { return mark == "," && startsClause && !self.isCorrection(after: index, in: words) }
        return mark == "," ? startsClause || followsComma : self.sentenceEnds.contains(mark) && followsComma
    }

    private static func startsSentence(_ index: Int, in words: [String]) -> Bool {
        index == 0 || words[index - 1].last.map(self.sentenceEnds.contains) == true
    }

    /// "He comes on Monday. I mean, he comes on Tuesday." Both sentences start alike, so the reader needs the "I mean".
    private static func isCorrection(after index: Int, in words: [String]) -> Bool {
        let next = words[(index + 2)...].prefix(2).map(self.core)
        guard next.count == 2, self.subjects.contains(next[0]) else { return true }
        return zip(words[..<index], words[..<index].dropFirst()).suffix(30).contains { self.core($0) == next[0] && self.core($1) == next[1] }
    }

    private static func remove(at index: Int, from words: inout [String]) {
        let mark = words[index + 1].last ?? ","
        let startsSentence = self.startsSentence(index, in: words)
        words.removeSubrange(index...(index + 1))
        guard index > 0 else { self.capitalize(0, in: &words); return }
        guard mark == "," else {
            // "It's inexpensive, you know." The question mark of "you know?" does not make the sentence a question.
            words[index - 1] = words[index - 1].dropLast() + (mark == "?" ? "." : String(mark))
            return
        }
        guard index < words.count else { return }
        if startsSentence { self.capitalize(index, in: &words); return }
        // The speaker started again after the aside: "it's, you know, it's real colorful".
        for count in (1...3).reversed() where index >= count && index + count <= words.count {
            let before = words[(index - count)..<index].map(self.core)
            if before == words[index..<(index + count)].map(self.core) {
                let capital = words[index - count].first?.isUppercase == true
                words.removeSubrange((index - count)..<index)
                if capital { self.capitalize(index - count, in: &words) }
                return
            }
        }
        if words[index - 1].hasSuffix(","), self.unfinished.contains(self.core(words[index - 1])) { words[index - 1].removeLast() }
    }

    private static func capitalize(_ index: Int, in words: inout [String]) {
        guard words.indices.contains(index) else { return }
        words[index] = words[index].prefix(1).uppercased() + words[index].dropFirst()
    }

    private static func core(_ word: String) -> String {
        word.trimmingCharacters(in: .punctuationCharacters).replacingOccurrences(of: "’", with: "'").lowercased()
    }
}
