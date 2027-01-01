import Foundation

/// macOS ships a sorted dictionary. Map it on the first near miss and look up just those words.
/// If it is unavailable, require the letters to agree exactly.
public enum EnglishWords {
    public static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "urm", "hm", "hmm", "mm", "mmm"]
    private static let words = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"), options: .alwaysMapped)
    private static let extra: Set<String> = [
        "box", "gonna", "gotta", "wanna", "kinda", "sorta", "yeah", "okay", "yep", "nope", "alright", "latte",
        "workflow", "login", "logout", "password", "software", "hardware", "dashboard", "browser", "backend",
        "frontend", "server", "upload", "update", "backup", "link", "unmute", "screenshot", "appstore", "timeline",
        "checkout", "signup", "deadline", "feedback", "coworker", "teammate", "roadmap", "chat", "spun", "workday",
        "app", "blog", "bluetooth", "chatbot", "database", "download", "email", "emoji", "hashtag", "hotspot",
        "inbox", "internet", "laptop", "online", "pixel", "playlist", "plugin", "podcast", "reboot", "selfie",
        "senor", "senora", "smartphone", "smartwatch", "startup", "webcam", "website", "wifi",
    ]

    private static let cacheLock = NSLock()
    private static var containsCache: [String: Bool] = [:]
    private static var nameCache: [String: Bool] = [:]

    public static func contains(_ word: String) -> Bool {
        if let hit = self.cacheLock.withLock({ self.containsCache[word] }) { return hit }
        let found = self.computeContains(word)
        self.cacheLock.withLock {
            if self.containsCache.count >= 8192 { self.containsCache.removeAll(keepingCapacity: true) }
            self.containsCache[word] = found
        }
        return found
    }

    private static func computeContains(_ word: String) -> Bool {
        if self.lookup(word) { return true }
        if word.hasSuffix("in"), self.lookup(word + "g") { return true }
        for suffix in ["ies", "ied", "ier", "iest"] where word.hasSuffix(suffix) {
            if self.lookup(String(word.dropLast(suffix.count)) + "y") { return true }
        }
        for suffix in ["s", "es", "ed", "ing", "er", "est"] where word.hasSuffix(suffix) {
            let stem = String(word.dropLast(suffix.count))
            if self.lookup(stem) || self.lookup(stem + "e") { return true }
            if let last = stem.last, last == stem.dropLast().last, !"aeiou".contains(last),
               self.lookup(String(stem.dropLast())) { return true }
        }
        return false
    }

    public static func isName(_ word: String) -> Bool {
        if let hit = self.cacheLock.withLock({ self.nameCache[word] }) { return hit }
        let found = self.lookup(word, capitalized: true)
        self.cacheLock.withLock {
            if self.nameCache.count >= 4096 { self.nameCache.removeAll(keepingCapacity: true) }
            self.nameCache[word] = found
        }
        return found
    }

    private static func lookup(_ word: String, capitalized: Bool = false) -> Bool {
        guard !word.isEmpty else { return false }
        if !capitalized && self.extra.contains(word) { return true }
        guard let words, !words.isEmpty else { return true }
        return words.withUnsafeBytes { bytes in
            let lines = bytes.bindMemory(to: CChar.self)
            let length = word.utf8.count
            return word.withCString { key in
                var low = 0, high = lines.count
                while low < high {
                    var start = (low + high) / 2
                    while start > low, lines[start - 1] != 10 { start -= 1 }
                    var end = start
                    while end < high, lines[end] != 10 { end += 1 }
                    let order = strncasecmp(lines.baseAddress! + start, key, min(length, end - start))
                    if order == 0, length == end - start {
                        if (lines[start] != key[0]) == capitalized { return true }
                        // "May" comes just before "may".
                        if capitalized { high = start } else { low = end + 1 }
                        continue
                    }
                    if order < 0 || (order == 0 && end - start < length) { low = end + 1 } else { high = start }
                }
                return false
            }
        }
    }
}
