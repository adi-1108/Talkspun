import Foundation

// "literal comma" becomes "," and "literal new line" starts a new line. The word "literal" keeps ordinary sentences about
// commas and periods as they are.
// Adapted from FluidVoice (GPLv3), ASRService+SpokenPunctuationFormatting.swift.

enum SpokenSymbols {
    private enum Spacing {
        /// Hugs the word before it: `yes, `
        case after
        /// Hugs the word after it: ` (yes`
        case before
        /// Hugs both: `a/b`
        case tight
        /// Stands alone: `a + b`
        case spaced
        /// Opens, then closes, then opens again.
        case paired
    }

    private struct Symbol {
        let text: String
        let spacing: Spacing
        var isSpace: Bool { self.text.allSatisfy(\.isWhitespace) }
        var startsLine: Bool { self.text.first == "\n" }
        var isEndMark: Bool { [",", ".", "?", "!", ":", ";", "..."].contains(self.text) }
    }

    private enum Part {
        case text(String)
        case symbol(Symbol)

        var isBlank: Bool {
            if case let .text(text) = self { text.allSatisfy(\.isBlank) } else { false }
        }
    }

    private static let table: [(String, Spacing, [String])] = [
        (",", .after, ["comma"]),
        (".", .after, ["period", "full stop"]),
        (".", .tight, ["dot"]),
        ("?", .after, ["question mark", "questionmark"]),
        ("!", .after, ["exclamation mark", "exclamation point", "bang"]),
        (":", .after, ["colon"]),
        (";", .after, ["semicolon", "semi colon"]),
        ("...", .after, ["ellipsis", "dot dot dot", "three dots"]),
        ("/", .tight, ["slash", "forward slash", "forwardslash"]),
        ("\\", .tight, ["backslash", "back slash"]),
        ("-", .tight, ["hyphen"]),
        ("-", .spaced, ["dash", "minus sign"]),
        ("—", .spaced, ["em dash", "long dash"]),
        ("–", .spaced, ["en dash"]),
        ("(", .before, ["open parenthesis", "open parentheses", "left parenthesis", "left parentheses", "open paren", "left paren"]),
        (")", .after, ["close parenthesis", "close parentheses", "right parenthesis", "right parentheses", "close paren", "right paren"]),
        ("[", .before, ["open bracket", "left bracket", "open square bracket", "left square bracket"]),
        ("]", .after, ["close bracket", "right bracket", "close square bracket", "right square bracket"]),
        ("{", .before, ["open brace", "left brace", "open curly brace", "left curly brace", "open curly bracket", "left curly bracket"]),
        ("}", .after, ["close brace", "right brace", "close curly brace", "right curly brace", "close curly bracket", "right curly bracket"]),
        ("<", .before, ["open angle bracket", "left angle bracket", "less than sign"]),
        (">", .after, ["close angle bracket", "right angle bracket", "greater than sign"]),
        ("\"", .paired, ["quote", "quotes", "quotation mark", "double quote"]),
        ("\"", .before, ["open quote", "opening quote", "open double quote", "opening double quote"]),
        ("\"", .after, ["close quote", "closing quote", "close double quote", "closing double quote"]),
        ("'", .paired, ["single quote"]),
        ("'", .tight, ["apostrophe"]),
        ("@", .tight, ["at the rate", "at sign", "commercial at"]),
        ("&", .spaced, ["ampersand", "and sign"]),
        ("+", .spaced, ["plus sign", "plus"]),
        ("=", .spaced, ["equals sign", "equal sign", "equal", "equals"]),
        ("%", .after, ["percent sign", "percentage sign", "percent"]),
        ("$", .before, ["dollar sign", "dollar"]),
        ("#", .tight, ["hash", "hash sign", "hashtag", "pound sign", "number sign"]),
        ("*", .tight, ["asterisk", "star symbol"]),
        ("_", .tight, ["underscore"]),
        ("|", .tight, ["pipe", "vertical bar"]),
        ("~", .tight, ["tilde"]),
        ("^", .tight, ["caret"]),
        ("`", .tight, ["backtick", "back tick"]),
        ("\n", .tight, ["new line", "next line"]),
        ("\n\n", .tight, ["new paragraph", "next paragraph"]),
        ("\t", .tight, ["tab"]),
        (" ", .tight, ["space"]),
    ]
    private static let symbols = Dictionary(uniqueKeysWithValues: table.flatMap { text, spacing, phrases in
        phrases.map { ($0, Symbol(text: text, spacing: spacing)) }
    })
    private static let longestPhrase = 3

    static func apply(to text: String) -> String {
        guard text.mentions("literal") else { return text }
        let tokens = self.tokens(in: text)
        var parts: [Part] = []
        var index = 0
        while index < tokens.count {
            if let (symbol, end) = self.command(in: tokens, at: index) {
                parts.append(.symbol(symbol))
                index = end
            } else {
                parts.append(.text(tokens[index]))
                index += 1
            }
        }
        return self.render(self.withoutHeardPunctuation(self.withoutStrayCommas(parts)))
    }

    /// Words and the text between them, in turn.
    private static func tokens(in text: String) -> [String] {
        var tokens: [String] = []
        var lastIsWord: Bool?
        for character in text {
            let isWord = character.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains)
            if isWord == lastIsWord { tokens[tokens.count - 1].append(character) } else { tokens.append(String(character)) }
            lastIsWord = isWord
        }
        return tokens
    }

    /// The symbol for "literal" and the longest phrase after it, with nothing but spaces between the words.
    private static func command(in tokens: [String], at start: Int) -> (Symbol, end: Int)? {
        guard tokens[start].lowercased() == "literal" else { return nil }
        var phrase = "", index = start, found: (Symbol, end: Int)?
        for _ in 0..<self.longestPhrase {
            guard index + 2 < tokens.count, tokens[index + 1].allSatisfy(\.isBlank) else { break }
            index += 2
            phrase += (phrase.isEmpty ? "" : " ") + tokens[index].lowercased()
            if let symbol = self.symbols[phrase] { found = (symbol, index + 1) }
        }
        return found
    }

    /// People say a comma between symbols without wanting one: "literal open paren literal comma literal close paren".
    private static func withoutStrayCommas(_ parts: [Part]) -> [Part] {
        let marks = Set("+=%-—–/\\@#$&*_|~^<>()[]{}\"'`.?!:;")
        func isMark(_ part: Part?) -> Bool {
            if case let .symbol(symbol) = part { symbol.text.first.map(marks.contains) ?? false } else { false }
        }
        return parts.enumerated().filter { index, part in
            guard case let .symbol(comma) = part, comma.text == "," else { return true }
            let before = parts[..<index].last { !$0.isBlank }, after = parts[(index + 1)...].first { !$0.isBlank }
            if isMark(before), isMark(after) { return false }
            if case let .symbol(next) = after, next.text == "%", case let .text(number) = before {
                return number.last.map { !"0123456789".contains($0) } ?? true
            }
            return true
        }.map(\.element)
    }

    /// The speech model hears the pause around a line break as the end of a sentence: "First. literal new line. Second".
    private static func withoutHeardPunctuation(_ parts: [Part]) -> [Part] {
        var parts = parts
        for index in parts.indices {
            guard case let .symbol(symbol) = parts[index] else { continue }
            // It also writes a comma for the pause before a spoken mark: "to buy, literal colon, twine".
            if symbol.isEndMark {
                if index > 0, case let .text(before) = parts[index - 1], before.trimmingEnd(\.isBlank) == "," { parts[index - 1] = .text("") }
                if index + 1 < parts.count, case let .text(after) = parts[index + 1], after.trimmingEnd(\.isBlank) == "," { parts[index + 1] = .text(" ") }
            }
            guard symbol.isSpace else { continue }
            if index > 0, case let .text(before) = parts[index - 1] {
                let trimmed = before.trimmingEnd(\.isBlank)
                if trimmed.hasSuffix("."), !trimmed.hasSuffix(".."), !self.isParagraph(parts[..<(index - 1)]) { parts[index - 1] = .text(String(trimmed.dropLast())) }
            }
            if index + 1 < parts.count, case let .text(after) = parts[index + 1] {
                let trimmed = after.drop(while: \.isBlank), rest = trimmed.dropFirst()
                if let mark = trimmed.first, mark == "." || (mark == "," && symbol.startsLine), rest.first != mark {
                    parts[index + 1] = .text(String(rest.drop(while: \.isBlank)))
                }
            }
        }
        return parts
    }

    /// Full sentences keep their period before a line break, a greeting or a list item does not get one.
    private static func isParagraph(_ parts: ArraySlice<Part>) -> Bool {
        var words = 0
        for part in parts.reversed() {
            guard case let .text(text) = part else {
                if case let .symbol(symbol) = part, symbol.startsLine { return false }
                continue
            }
            if text.contains(where: ".?!".contains) { return true }
            words += text.first?.isLetter == true ? 1 : 0
            if words > 8 { return true }
        }
        return false
    }

    private static func render(_ parts: [Part]) -> String {
        var result = ""
        var open: Set<String> = []
        var skipsBlank = false
        for (index, part) in parts.enumerated() {
            if skipsBlank, part.isBlank { continue }
            skipsBlank = false
            guard case let .symbol(symbol) = part else {
                if case let .text(text) = part { result += text }
                continue
            }
            var spacing = symbol.spacing
            if spacing == .paired {
                spacing = open.contains(symbol.text) ? .after : .before
                open.formSymmetricDifference([symbol.text])
            }
            if spacing != .before { result = result.trimmingEnd(\.isBlank) }
            if spacing == .spaced, !result.isEmpty, result.last?.isNewline != true { result += " " }
            result += symbol.text
            if spacing == .spaced, parts[(index + 1)...].contains(where: { !$0.isBlank }) { result += " " }
            skipsBlank = spacing != .after
        }
        return result
    }
}

extension Character {
    /// A space or tab, not a line break.
    var isBlank: Bool { self.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains) }
}

extension String {
    func trimmingEnd(_ matches: (Character) -> Bool) -> String {
        String(self[..<(self.lastIndex { !matches($0) }.map(self.index(after:)) ?? self.startIndex)])
    }
}
