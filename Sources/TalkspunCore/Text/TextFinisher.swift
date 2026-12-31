import Foundation
import TalkspunModel

// Speech model output in, text to deliver out. The order matters. Symbols and emoji are written before cleanup, so the model
// sees them in place. Amounts wait until after it, because in "nine no sorry five dollars" it has to see two numbers.

public final class TextFinisher: TextFinishing, @unchecked Sendable {
    private let model: CleanupModel
    private let lock = NSLock()
    /// The rules of the last vocabulary. Compiling them again for every dictation would take longer than all other steps.
    private(set) var compiled: (entries: [VocabularyEntry], rules: VocabularyRules)?

    public convenience init() { self.init(model: CleanupModel()) }

    init(model: CleanupModel) { self.model = model }

    public func warmUp() {
        self.model.warmUp()
        var preferences = Preferences()
        preferences.cleanup = true
        preferences.spokenSymbols = true
        // Compiles the patterns and reads the emoji names, so the first real dictation does not wait for them.
        _ = self.finish("literal comma slash fire emoji one euro one cent one parameter one token per second", language: "en",
                        destination: Destination(appName: "slack"), rules: VocabularyRules([]), preferences: preferences)
    }

    public func finish(_ heard: String, language: String?, destination: Destination, vocabulary: [VocabularyEntry],
                       preferences: Preferences) -> String {
        self.finish(heard, language: language, destination: destination, rules: self.rules(for: vocabulary), preferences: preferences)
    }

    private func finish(_ heard: String, language: String?, destination: Destination, rules: VocabularyRules,
                        preferences: Preferences) -> String {
        // Cleanup knows English only. "Er" and "um" are real words in German, Dutch and Portuguese.
        let cleans = preferences.cleanup && (language ?? "en") == "en" && English.isLikely(heard)
        var text = cleans ? SplitCorrections.join(Asides.remove(from: Fillers.remove(from: heard))) : heard
        let opening: VocabularyRules.Rule?
        (text, opening) = rules.apply(to: text)
        if preferences.spokenSymbols {
            text = Self.writeEmoji(in: SpokenSymbols.apply(to: text), finished: false)
        }
        if cleans {
            let cleaned = self.model.clean(text)
            text = Self.keepsLiteralNames(of: text, in: cleaned) ? cleaned : text
        }
        if preferences.spokenSymbols {
            text = LiteralCommands.apply(to: Self.writeEmoji(in: text, finished: true), in: destination)
            text = text.utf8.count > 65536 ? text : Quantities.format(text)
        }
        text = Continuation.join(text, after: destination.precedingText)
        return rules.restoreSpelling(in: text, opening: opening)
    }

    private static func writeEmoji(in text: String, finished: Bool) -> String {
        SpokenEmoji.rules(for: text)?.apply(to: text, finished: finished) ?? text
    }

    /// "literal fire emoji" asks for the words. If cleanup dropped them, its answer is not used.
    private static func keepsLiteralNames(of text: String, in cleaned: String) -> Bool {
        guard text.mentions("literal"), let emoji = SpokenEmoji.rules(for: text) else { return true }
        var kept = emoji.literalNames(in: cleaned)
        return emoji.literalNames(in: text).allSatisfy { name in
            kept.firstIndex(of: name).map { kept.remove(at: $0) } != nil
        }
    }

    private func rules(for vocabulary: [VocabularyEntry]) -> VocabularyRules {
        self.lock.withLock {
            if let compiled = self.compiled, compiled.entries == vocabulary { return compiled.rules }
            let rules = VocabularyRules(vocabulary)
            self.compiled = (vocabulary, rules)
            return rules
        }
    }
}
