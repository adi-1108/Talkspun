import Foundation

// People raise their voice before they correct themselves, and the speech model then hears a question or a new sentence:
// "Call Rohan at four? No, five." This puts the correction back into one sentence, "at four, no, five", for the model to apply.

enum SplitCorrections {
    private static let kinds = [
        #"(?:[0-9]{1,2}(?::[0-9]{2})?|\#(numbers)|noon|midnight)(?:[ ]?[ap]\.?m\b)?"#,
        "(?:mon|tues|wednes|thurs|fri|satur|sun)day",
    ]
    private static let numbers = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"
    /// Both sides are of the same kind, and nothing follows the second one in its sentence.
    private static let patterns = kinds.map {
        NSRegularExpression.fixed("\\b(\($0))([.?]) no,?(?: (?:wait|sorry|actually),?)? (\($0))(?=[.?!]|$)")
    }
    /// "Is it at four? No, five." is a question with its answer.
    private static let questions = Set("""
        am are aren't can can't could couldn't did didn't do does doesn't don't had has hasn't have haven't he how is isn't it may might
        must shall she should shouldn't that they was wasn't were weren't what when where which who whose why will won't would wouldn't you
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let openers: Set = ["and", "but", "so", "or", "then", "well", "okay", "ok", "oh", "wait"]

    static func join(_ text: String) -> String {
        guard text.mentions("? no") || text.mentions(". no") else { return text }
        return self.patterns.reduce(text) { text, pattern in
            let source = text as NSString, result = NSMutableString(string: text)
            for match in pattern.matches(text).reversed() {
                let group = { source.substring(with: match.range(at: $0)) }
                guard group(2) == "." || !self.isQuestion(source.substring(to: match.range.location)) else { continue }
                result.replaceCharacters(in: match.range, with: "\(group(1)), no, \(group(3))")
            }
            return result as String
        }
    }

    /// Looks at the first word of every clause in the last sentence of `text`.
    private static func isQuestion(_ text: String) -> Bool {
        let sentence = text.split { ".?!\n".contains($0) }.last ?? ""
        return sentence.split(separator: ",").contains { clause in
            let words = clause.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ").map(String.init)
            return words.first { !self.openers.contains($0) }.map(self.questions.contains) == true
        }
    }
}
