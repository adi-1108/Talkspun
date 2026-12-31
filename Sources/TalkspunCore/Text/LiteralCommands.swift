import Foundation
import TalkspunModel

// "slash compact" becomes /compact in assistants, terminals and chat apps, and "ask at Paul" becomes "ask @Paul" in chat
// apps. Everywhere else, and wherever the words could be ordinary speech, they stay words.
// Adapted from FluidVoice (GPLv3), ASRService+DictationLiteralFormatting.swift.

enum LiteralCommands {
    private static let chatApps = ["slack", "discord", "teams"]
    private static let commandApps = chatApps + [
        "codex", "chatgpt", "claude", "cursor", "windsurf", "terminal", "iterm", "warp", "ghostty", "kitty", "alacritty",
    ]

    private static let command = NSRegularExpression.fixed(
        #"(?<![\p{L}\p{N}_])(?:(?:forward[ \t]+)?slash|/)[ \t]+([a-z][a-z0-9_-]{1,39})(?![\p{L}\p{N}_-])"#
    )
    private static let loneCommand = NSRegularExpression.fixed(#"^/[a-z][a-z0-9_-]{1,39}\.$"#)
    private static let commandVerbs: Set = [
        "call", "choose", "do", "enter", "execute", "open", "pick", "press", "run", "say", "select", "send", "start", "try",
        "type", "use", "write",
    ]
    /// Paths and ordinary sentences: "slash documents", "slash the budget".
    private static let notCommands = Set("""
        a all an and as at back backslash be been being bin by comma costs desktop documents dot downloads etc for forward from
        her his home in is it library local mark my of on or our period prices private question quote quotes semicolon slash
        slashes source sources src that the their them these this those tmp to user users usr var volumes was were with without
        your
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static let mention = NSRegularExpression.fixed(
        #"(?<![\p{L}\p{N}_@])[Aa]t[ \t]+(sign[ \t]+)?(\p{Lu}[\p{L}\p{N}_-]*(?:[ \t]+\p{Lu}[\p{L}\p{N}_-]*){0,2})(?![\p{L}\p{N}_'’-])"#,
        options: []
    )
    private static let mentionVerbs: Set = ["ask", "cc", "dm", "hello", "hey", "hi", "invite", "notify", "ping", "tag", "tell"]

    static func apply(to text: String, in destination: Destination) -> String {
        guard text.contains("/") || ["slash", "at "].contains(where: { text.mentions($0) }) else { return text }
        let app = [destination.appName, destination.bundleID, destination.windowTitle].compactMap { $0?.lowercased() }.joined(separator: " ")
        var text = text
        if self.commandApps.contains(where: app.contains) {
            text = self.replace(self.command, in: text) { source, match in
                let name = source.substring(with: match.range(at: 1)).lowercased()
                let before = source.substring(to: match.range.location).trimmed
                guard !self.notCommands.contains(name),
                      before.last.map({ ".!?:;([{".contains($0) }) ?? true || self.commandVerbs.contains(before.lastWord) else { return nil }
                return "/" + name
            }
            // Cleanup ends every sentence with a period, and "/compact." is not a command.
            if !self.loneCommand.matches(text).isEmpty { text.removeLast() }
        }
        if self.chatApps.contains(where: app.contains) {
            text = self.replace(self.mention, in: text) { source, match in
                let isExplicit = match.range(at: 1).location != NSNotFound
                guard isExplicit || self.mentionVerbs.contains(source.substring(to: match.range.location).trimmed.lastWord) else { return nil }
                return "@" + source.substring(with: match.range(at: 2))
            }
        }
        return text
    }

    private static func replace(_ regex: NSRegularExpression, in text: String,
                                with replacement: (NSString, NSTextCheckingResult) -> String?) -> String {
        let source = text as NSString, result = NSMutableString(string: text)
        for match in regex.matches(text).reversed() {
            if let new = replacement(source, match) { result.replaceCharacters(in: match.range, with: new) }
        }
        return result as String
    }
}

private extension String {
    var lastWord: String { String(self.reversed().prefix { $0.isLetter }.reversed()).lowercased() }
}
