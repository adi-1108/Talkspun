import Foundation
import TalkspunStudent

// A dropped "not" turns a sentence around. When cleanup loses a negative, the words as heard are kept.
// Adapted from FluidVoice (GPLv3), QwenBlood.swift.

enum Negation {
    private static let terms: Set<Substring> = ["no", "not", "never", "none", "neither", "nor", "without", "cannot"]
    private static let numbers: Set<Substring> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    ]
    private static let days: Set<Substring> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    /// "There was no, wait" is a statement, not a correction.
    private static let statements: Set<Substring> = ["is", "was", "have", "has", "said", "with", "there", "and"]
    private static let verbs = Set("""
        am are be can can't could did didn't do does doesn't don't had has hasn't have is isn't it's may might must said says should that's
        was wasn't were will won't would wouldn't
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// The scanner in C says yes to almost every text in under a microsecond. Only when it does not, the rules below decide.
    static func isKept(from input: String, in output: String) -> Bool {
        var before = input, after = output
        let kept = before.withUTF8 { before in
            after.withUTF8 { after in
                student_negation_kept(before.baseAddress, before.count, after.baseAddress, after.count)
            }
        }
        return kept == 1 || self.isKeptUnicode(from: input, in: output)
    }

    /// The full rules. The C scanner may be stricter, but it must never say yes where these say no.
    static func isKeptUnicode(from input: String, in output: String) -> Bool {
        if input == output { return true }
        let before = self.negatives(in: input)
        guard !before.isEmpty else { return true }
        let after = self.negatives(in: output)
        return before.allSatisfy { word, count in
            let left = after[word] ?? (all: 0, corrections: 0)
            return count.all - left.all <= max(0, count.corrections - left.corrections)
        }
    }

    /// How often each negative occurs, and how many of these are a "no" that only corrects a mistake and may go.
    private static func negatives(in text: String) -> [Substring: (all: Int, corrections: Int)] {
        let spoken = text.replacingOccurrences(of: "’", with: "'"), text = spoken.lowercased()
        func words(_ text: String) -> [Substring] { text.split { !$0.isLetter && !$0.isNumber && $0 != "'" } }
        let original = words(spoken), words = words(text)
        var counts: [Substring: (all: Int, corrections: Int)] = [:]
        for (index, word) in words.enumerated() where self.terms.contains(word) || word.hasSuffix("n't") {
            let isCorrection = word == "no" && (self.isCorrection(at: index, of: words, in: text)
                || (original.count == words.count && self.isBetweenCommas(at: index, of: original)))
            counts[word, default: (0, 0)].all += 1
            counts[word, default: (0, 0)].corrections += isCorrection ? 1 : 0
        }
        return counts
    }

    /// "Call Quinn, no, Wes." Between two commas "no" is a correction or a remark, and the engine only proposes to drop it when both
    /// sides fill the same place in the sentence. Without both commas it can be a real no: "We use Slack, no Teams". So can a no
    /// before a full sentence: "I asked for tea, no, milk is fine".
    private static func isBetweenCommas(at index: Int, of words: [Substring]) -> Bool {
        let word = words[index], text = word.base
        guard !words[(index + 1)...].prefix(6).contains(where: { self.verbs.contains($0.lowercased()) }) else { return false }
        return text[..<word.startIndex].last { $0 != " " } == "," && text[word.endIndex...].first == ","
    }

    /// "At four, no, five" and "on Monday, no wait, Tuesday". Cleanup is meant to remove that "no".
    private static func isCorrection(at index: Int, of words: [Substring], in text: String) -> Bool {
        guard index > 0, index + 1 < words.count else { return false }
        func isNumber(_ word: Substring) -> Bool { self.numbers.contains(word) || Int(word) != nil }
        let before = words[index - 1], after = words[index + 1], rest = text[words[index].startIndex...]
        if isNumber(before), isNumber(after) { return true }
        if self.days.contains(before), self.days.contains(after) { return true }
        if rest.hasPrefix("no i meant ") || rest.hasPrefix("no i mean ") { return true }
        return index + 2 < words.count && !self.statements.contains(before) && (rest.hasPrefix("no wait ") || rest.hasPrefix("no sorry "))
    }
}
