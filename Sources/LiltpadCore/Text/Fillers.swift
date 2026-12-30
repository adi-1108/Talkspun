import Foundation

// Takes out "um" and "uh" before anything else looks at the text.
// Adapted from FluidVoice (GPLv3), ASRService.swift.

enum Fillers {
    /// Only sounds without a meaning. "Ah", "ugh" and "to err" are words people want to keep.
    private static let sounds: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "urm", "hm", "hmm", "mm", "mmm"]
    /// "Uh huh", "uh oh" and "mm hmm" are answers.
    private static let answers: Set<String> = ["uh huh", "uh oh", "mm hmm", "mm hm"]
    /// Not brackets, quotes or code: "[um]" was put there on purpose.
    private static let marks = CharacterSet(charactersIn: ".,?!;:…-–—")

    static func remove(from text: String) -> String {
        let words = text.split(separator: " ")
        var kept: [String] = []
        var index = 0
        /// Set when the filler that was just removed carried the capital of its sentence.
        var opensSentence = false
        while index < words.count {
            let word = words[index], sound = word.trimmingCharacters(in: self.marks)
            index += 1
            guard self.sounds.contains(sound.lowercased()), !self.isWord(sound, after: kept.last) else {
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
