import Foundation
import TalkspunModel

// Takes out "um" and "uh" before anything else looks at the text.
// Adapted from FluidVoice (GPLv3), ASRService.swift.

enum Fillers {
    /// "Uh huh", "uh oh" and "mm hmm" are answers.
    private static let answers: Set<String> = ["uh huh", "uh oh", "mm hmm", "mm hm"]
    /// Not brackets, quotes or code: "[um]" was put there on purpose.
    private static let marks = CharacterSet(charactersIn: ".,?!;:…-–—")

    static func remove(from text: String) -> String {
        guard self.mayContainFillerOrTrailingDots(text) else { return text }
        let words = text.split(separator: " ")
        var kept: [String] = []
        var index = 0
        /// Set when the filler that was just removed carried the capital of its sentence.
        var opensSentence = false
        while index < words.count {
            let word = words[index], sound = word.trimmingCharacters(in: self.marks)
            index += 1
            guard EnglishWords.fillers.contains(sound.lowercased()), !self.isWord(sound, after: kept.last) else {
                // "Hmm, let me think" becomes "Let me think". Names like "iPhone" stay as they are.
                let isPlain = sound.allSatisfy { $0.isLowercase || "'’".contains($0) }
                kept.append(opensSentence && isPlain ? word.prefix(1).uppercased() + word.dropFirst() : String(word))
                opensSentence = false
                continue
            }
            opensSentence = opensSentence || sound.first?.isUppercase == true
            if index < words.count, self.answers.contains("\(word) \(words[index].trimmingCharacters(in: self.marks))".lowercased()) {
                // The hyphen keeps cleanup from taking one half away.
                kept.append(word + "-" + words[index])
                index += 1
                opensSentence = false
            } else if let end = word.last, ".?!…".contains(end), let last = kept.last?.last, !".?!…".contains(last) {
                // "Did you see it, um?" is still a question.
                kept[kept.count - 1] = kept[kept.count - 1].trimmingEnd { $0 == "," } + String(end)
            }
        }
        return self.withoutTrailingDots(kept.joined(separator: " "))
    }

    /// Fast zero-allocation pre-check. True when the text may contain a filler word, trailing dots, or double spaces.
    private static func mayContainFillerOrTrailingDots(_ text: String) -> Bool {
        var str = text
        return str.withUTF8 { bytes in
            let n = bytes.count
            guard n > 0 else { return false }
            if bytes[0] == 0x20 || bytes[n - 1] == 0x20 { return true }
            // Trailing "..." or UTF-8 ellipsis "…" (E2 80 A6)
            if n >= 3 && ((bytes[n - 1] == 0x2E && bytes[n - 2] == 0x2E && bytes[n - 3] == 0x2E)
                || (bytes[n - 3] == 0xE2 && bytes[n - 2] == 0x80 && bytes[n - 1] == 0xA6)) { return true }
            var i = 0
            while i < n {
                if bytes[i] == 0x20 && i + 1 < n && bytes[i + 1] == 0x20 { return true }
                // Check for 2-3 letter filler candidate: [uehm][mhr]{1,2} at a word boundary
                let b = bytes[i] | 32
                if (b == 117 || b == 101 || b == 104 || b == 109) // u, e, h, m
                    && (i == 0 || !Self.isASCIIAlpha(bytes[i - 1])) {
                    var j = i + 1
                    while j < n && j - i <= 3 && Self.isASCIIAlpha(bytes[j]) { j += 1 }
                    let len = j - i
                    if (len == 2 || len == 3) && (j == n || !Self.isASCIIAlpha(bytes[j])) {
                        let c1 = bytes[i + 1] | 32
                        if c1 == 109 || c1 == 104 || c1 == 114 { // m, h, r
                            if len == 2 { return true }
                            let c2 = bytes[i + 2] | 32
                            if c2 == 109 || c2 == 104 { return true }
                        }
                    }
                    i = j
                    continue
                }
                i += 1
            }
            return false
        }
    }

    @inline(__always)
    private static func isASCIIAlpha(_ b: UInt8) -> Bool {
        (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
    }

    /// The speech model writes "..." when the recording ends in silence. A wanted ellipsis is said as "literal ellipsis".
    private static func withoutTrailingDots(_ text: String) -> String {
        guard text.hasSuffix("...") || text.hasSuffix("…") else { return text }
        let end = text.trimmingEnd { $0 == "." || $0 == "…" }
        return end.isEmpty ? "" : end + "."
    }

    /// "The ER", "a 50 mm lens" and "in mm" are not hesitation.
    private static func isWord(_ sound: String, after previous: String?) -> Bool {
        if sound == sound.uppercased() { return true }
        guard sound == "mm", let previous else { return false }
        return previous.last?.isNumber == true || ["in", "per", "few"].contains(previous) || NumberWords.value(of: previous) != nil
    }
}
