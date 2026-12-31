import Foundation

// Joins new text to what is already in the field: a space where one is missing, and a capital or small first letter.
// Without the text before the cursor nothing changes.
// Adapted from FluidVoice (GPLv3), ASRService.swift.

enum Continuation {
    /// English words that are never names, so a small letter is safe in the middle of a sentence. The old rule made every first
    /// word small and turned "Rohan" into "rohan", "I" into "i" and every German noun wrong.
    private static let ordinaryWords = Set("""
        a about actually after all also an and another any are as at back basically be because been before being both but by call
        can can't come could did didn't do does doesn't don't each either even every everything first for from get give go going
        had has have he he's her here hers him his how however if in instead into is isn't it it's its just keep last later
        let let's like look make many maybe more most much my need never next no not nothing now of on once one only or
        other our over perhaps please probably put really right same see send she she's should since so some something
        sometimes soon still such take tell than thank thanks that that's the their them then there there's these they they'll
        they're they've this those three to today tomorrow too try two under unless until up use very was wasn't we we'll we're
        we've well were what what's when where whether which while who whose why will with without won't would yes yesterday yet
        you you'll you're you've your
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let closers = Set("\"'”’»›)]}」』")
    /// No space after these, or before the ones below.
    private static let openers = Set("([{“‘«/\\@#_`")
    private static let marks = Set(".,?!:;)]}%…”’»")

    static func join(_ text: String, after preceding: String) -> String {
        guard let last = preceding.last, let first = text.first else { return text }
        let text = self.capitalize(text, after: preceding)
        let needsSpace = !last.isWhitespace && !first.isWhitespace && !self.openers.contains(last) && !self.marks.contains(first)
            && !(last.isSpaceless && first.isSpaceless)
        return needsSpace ? " " + text : text
    }

    private static func capitalize(_ text: String, after preceding: String) -> String {
        let word = text.prefix { $0.isLetter || $0 == "'" || $0 == "’" }
        guard let letter = word.first, letter.isLetter else { return text }
        // The last character that says where in a sentence we are.
        let before = preceding.reversed().first { $0.isNewline || !($0.isBlank || self.closers.contains($0)) }
        let startsSentence = before.map { $0.isNewline || ".!?".contains($0) } ?? true
        if startsSentence {
            // Leave "iPhone" and "talkspun.app" alone.
            let rest = text.dropFirst(word.count)
            guard word.dropFirst().allSatisfy({ !$0.isUppercase }), !(rest.first == "." && rest.dropFirst().first?.isLetter == true) else { return text }
            return letter.uppercased() + text.dropFirst()
        }
        let folded = word.lowercased().replacingOccurrences(of: "’", with: "'")
        guard self.ordinaryWords.contains(folded), word.dropFirst().allSatisfy({ !$0.isUppercase }) else { return text }
        return letter.lowercased() + text.dropFirst()
    }
}

private extension Character {
    /// Chinese and Japanese characters. These languages do not put spaces between words.
    var isSpaceless: Bool {
        self.unicodeScalars.first.map { (0x2E80...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) || (0xFF00...0xFF9F).contains($0.value) } ?? false
    }
}
