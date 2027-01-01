import Foundation

// "And when the, when the trains, I haven't I haven't checked": people start a phrase again before they get through it.
// The cleanup model takes out short repeats. Apple's transcriber writes all of them, so the rest go here.

enum Restarts {
    private static func set(_ words: String) -> Set<String> { Set(words.split(whereSeparator: \.isWhitespace).map(String.init)) }
    private static let contractions = "i'm i'll i've i'd we're we'll we've they're they'll they've he's she's it's"
    /// Nobody says these twice on purpose.
    private static let single = set("a an the my our your their when \(contractions)")
    /// A phrase cannot end here, so a comma after it is hesitation. "Come on, come on" and "I did it, I did it" are not.
    private static let unfinished = set("a an the my our your their his of for from with at i we he she they \(contractions)")
    /// One of these has to be in a phrase. Names and calls like "New York New York" and "bye now bye now" have none.
    private static let common = unfinished.union(set("in to it you was were have has had do does did would could should can will"))
    private static let meant: Set = ["thank you", "love you", "do it", "you can do it"]
    private static let longest = 5

    static func remove(from text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        guard words.count > 1 else { return text }
        let sounds = words.map { $0.lowercased().replacingOccurrences(of: "’", with: "'").trimmingEnd { $0 == "," } }
        var kept: [Substring] = [], index = 0, capital = false
        while index < words.count {
            let length = (1...self.longest).reversed().first { self.isRestart(at: index, length: $0, words: words, sounds: sounds) }
            if let length {
                // The second try goes on, so the first one goes. It may have opened the sentence.
                capital = capital || words[index].first?.isUppercase == true
                index += length
                continue
            }
            kept.append(capital ? Substring(words[index].prefix(1).uppercased() + words[index].dropFirst()) : words[index])
            capital = false
            index += 1
        }
        return kept.count == words.count ? text : kept.joined(separator: " ")
    }

    private static func isRestart(at start: Int, length: Int, words: [Substring], sounds: [String]) -> Bool {
        let middle = start + length, end = middle + length
        guard end <= sounds.count, sounds[start] == sounds[middle], sounds[start..<middle] == sounds[middle..<end] else { return false }
        let phrase = sounds[start..<middle]
        // Numbers, quotes, brackets and ends of sentences are left alone.
        guard phrase.allSatisfy({ word in
            !word.isEmpty && word.allSatisfy { $0.isLetter || $0 == "'" } && NumberWords.value(of: word) == nil
        }) else { return false }
        if length == 1 { return self.single.contains(sounds[start]) }
        guard phrase.contains(where: self.common.contains), !self.meant.contains(phrase.joined(separator: " ")) else { return false }
        return !words[middle - 1].hasSuffix(",") || self.unfinished.contains(sounds[middle - 1])
    }
}
