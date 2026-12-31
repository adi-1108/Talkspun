import Foundation
import TalkspunModel
import Testing
@testable import TalkspunCore

// What people get for what they say. The examples live in Fixtures/dictation.txt, one per line; the rest is here.

struct TextTests {
    struct Example: Sendable {
        var language: String?
        var heard = "", finished = "", destination = Destination(), vocabulary: [VocabularyEntry] = [], preferences = Preferences()
    }

    struct Section: Sendable, CustomTestStringConvertible {
        var title: String, examples: [Example]
        var testDescription: String { self.title }
    }

    static let finisher = TextFinisher()
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/dictation.txt")
    static let sections = read((try? String(contentsOf: fixture, encoding: .utf8)) ?? "")

    static func read(_ text: String) -> [Section] {
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t").replacingOccurrences(of: "·", with: " ")
        }
        var sections: [Section] = [], scene = Example()
        for line in text.components(separatedBy: "\n") where !line.isEmpty && line != "#" && !line.hasPrefix("# ") {
            let option = String(line.prefix { $0 != " " }), value = String(line.dropFirst(option.count + 1))
            switch option {
            case "##":
                sections.append(Section(title: value, examples: []))
                scene = Example()
            case "@cleanup": scene.preferences.cleanup = value != "off"
            case "@language": scene.language = value
            case "@name": scene.vocabulary.append(VocabularyEntry(spoken: [], written: value))
            case "@app": scene.destination.appName = value
            case "@before": scene.destination.precedingText = plain(value)
            case "@vocabulary", "@exact":
                let pair = value.components(separatedBy: " => ")
                scene.vocabulary.append(VocabularyEntry(spoken: pair[0].components(separatedBy: ", "), written: plain(pair[1]),
                                                        caseSensitive: option == "@exact"))
            default:
                let pair = line.components(separatedBy: " => ")
                scene.heard = plain(pair[0])
                scene.finished = plain(pair[pair.count - 1])
                sections[sections.count - 1].examples.append(scene)
            }
        }
        return sections
    }

    static func finish(_ heard: String, cleanup: Bool = true, symbols: Bool = true) -> String {
        var preferences = Preferences()
        preferences.cleanup = cleanup
        preferences.spokenSymbols = symbols
        return self.finisher.finish(heard, language: nil, destination: Destination(), vocabulary: [], preferences: preferences)
    }

    @Test(arguments: sections)
    func examples(_ section: Section) {
        #expect(!section.examples.isEmpty)
        for example in section.examples {
            let text = Self.finisher.finish(example.heard, language: example.language, destination: example.destination, vocabulary: example.vocabulary, preferences: example.preferences)
            #expect(text == example.finished, "heard: \(example.heard)")
        }
    }

    @Test func denseMarkerRunsAreBounded() {
        for phrase in ["bullet point can ", "bullet point is ", "dash a, "] {
            let text = String(repeating: phrase, count: 65_536 / phrase.utf8.count)
            let elapsed = ContinuousClock().measure {
                #expect(SpokenLists.layout(text) == nil)
            }
            #expect(elapsed < .milliseconds(100), "Repeated \(phrase) took \(elapsed)")
        }
    }

    @Test func theFixtureFileIsReadInFull() {
        #expect(Self.sections.count > 30)
        #expect(Self.sections.map(\.examples.count).reduce(0, +) > 450)
    }

    @Test(arguments: ["", " ", "\n", "🔥", ".", "…", "um", "Um.", "literal", "/", "\u{0}", "a\u{0}b"])
    func oddInputDoesNotBreakAnything(_ text: String) {
        _ = Self.finish(text)
        #expect(Self.finish(text, cleanup: false, symbols: false) == text)
    }

    @Test func listsHaveTheirOwnSwitch() {
        var options = Preferences()
        func finish(_ text: String) -> String {
            Self.finisher.finish(text, language: "en", destination: Destination(), vocabulary: [], preferences: options)
        }
        options.spokenSymbols = false
        #expect(finish("bullet point um send the file new line") == "- Send the file\n")
        options.lists = false
        options.cleanup = false
        options.spokenSymbols = true
        #expect(finish("bullet point milk new line") == "bullet point milk new line")
        #expect(finish("literal new line") == "\n")
    }

    @Test func switchesTurnTheirPartOff() {
        let heard = "um send send it literal comma it costs five euros fire emoji"
        #expect(Self.finish(heard, cleanup: false, symbols: false) == heard)
        #expect(Self.finish(heard, cleanup: false) == "um send send it, it costs €5 🔥")
        #expect(Self.finish("um it costs five euros", symbols: false).hasPrefix("It costs 5 euros"))
    }

    /// "Er" and "um" are words there, and cleanup would take them for fillers.
    @Test(arguments: [("Er mag Pizza.", "de"), ("Quero um café.", "pt"), ("Er was niemand.", "nl"), ("Hun er i Oslo.", "no")])
    func otherLanguagesKeepEveryWord(_ heard: String, _ language: String) {
        #expect(Self.finisher.finish(heard, language: language, destination: Destination(), vocabulary: [], preferences: Preferences()) == heard)
    }

    @Test func namesWithoutALanguageTag() {
        let entries = [VocabularyEntry(spoken: [], written: "Talkspun")]
        var preferences = Preferences()
        preferences.cleanup = false
        for (heard, expected) in [("talk spun", "talk spun"), ("talks pun", "talks pun"), ("Talkspan", "Talkspun")] {
            #expect(Self.finisher.finish(heard, language: nil, destination: Destination(), vocabulary: entries, preferences: preferences) == expected)
        }
    }

    @Test func warmingUpKeepsTheCompiledVocabulary() {
        let finisher = TextFinisher(), entries = [VocabularyEntry(spoken: ["merry gold"], written: "Marigold")]
        _ = finisher.finish("hello", language: "en", destination: Destination(), vocabulary: entries, preferences: Preferences())
        finisher.warmUp()
        #expect(finisher.compiled?.entries == entries)
    }

    // MARK: Long notes

    @Test(arguments: [40, 100, 250, 600, 2000, 10000])
    func longNotesKeepEveryWord(_ count: Int) {
        // Every sentence is different, so a lost or doubled piece shows up.
        let heard = (1...(count / 8)).map { "Row \($0 + 100) of the report has a wrong total." }.joined(separator: " ")
        #expect(Self.finish(heard) == heard)
        #expect(Self.finish(heard + " And um this is the end.") == heard + " And this is the end.")
        // Without punctuation there is no safe place to cut, but the words must all be there.
        let plain = heard.replacingOccurrences(of: ".", with: "").lowercased()
        #expect(Self.words(Self.finish(plain)) == Self.words(plain))
    }

    @Test func longNotesAreCleanedPieceByPiece() {
        let heard = (1...100).map { "We need to to update row \($0 + 100)." }.joined(separator: " ")
        #expect(Self.finish(heard) == heard.replacingOccurrences(of: "to to", with: "to"))
    }

    // MARK: Threads

    @Test func workFromManyThreadsAgrees() async {
        let examples = Self.sections.flatMap(\.examples)
        await withTaskGroup(of: Bool.self) { group in
            for example in examples + examples {
                group.addTask {
                    Self.finisher.finish(example.heard, language: example.language, destination: example.destination, vocabulary: example.vocabulary,
                                         preferences: example.preferences) == example.finished
                }
            }
            for await isRight in group { #expect(isRight) }
        }
    }

    // MARK: Spacing and capitals

    @Test(arguments: [
        ("hello", "", "hello"), ("hello", "Yes", " hello"), ("hello", "Yes ", "hello"), ("Hello", "Yes,", " Hello"),
        ("the end", "Done.", " The end"), ("the end", "Done.\n", "The end"), ("the end", "He said \"stop.\"", " The end"),
        ("The end", "This is", " the end"), ("I agree", "and", " I agree"), ("Berlin is far", "but", " Berlin is far"),
        (", and more", "one", ", and more"), ("file", "~/", "file"), ("name", "@", "name"), ("page", "(", "page"),
        ("iPhone", "Done.", " iPhone"), ("talkspun.app opens", "Done.", " talkspun.app opens"), ("你好", "我们", "你好"), ("OK", "is", " OK"),
    ])
    func continuesTheTextBeforeTheCursor(_ text: String, _ before: String, _ expected: String) {
        #expect(Continuation.join(text, after: before) == expected)
    }

    // MARK: Language

    @Test(arguments: ["Hello.", "OK", "Yes", "Send it", "Um.", "42", "Call Maya", "Sounds good", "Thanks", "GitHub", "Good morning everyone"])
    func shortEnglishIsEnglish(_ text: String) { #expect(English.isLikely(text)) }

    @Test(arguments: [
        "Ich habe um acht Uhr einen Termin beim Arzt.", "Je ne sais pas pourquoi il est parti.", "Um homem e uma mulher entraram na loja.",
        "No quiero ir a la escuela mañana.", "Vi må gå hjem nu.", "Ik weet niet of hij morgen komt.", "Nie wiem dlaczego on to zrobił.",
        "Привет, как дела?", "Добрий день, як справи?", "明日は雨が降るでしょう。", "오늘은 날씨가 좋아요.", "मैं कल दिल्ली जाऊँगा।", "أنا ذاهب إلى المنزل.",
    ])
    func otherLanguagesAreNotCleaned(_ text: String) {
        #expect(!English.isLikely(text))
        #expect(Self.finish(text) == text)
    }

    private static func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
}

extension TextTests {
    @Test func evidenceForTheWholeRun() {
        for marker in ["bullet point", "number", "step"] {
            let labels = marker == "bullet point" ? Array(repeating: marker, count: 3) : (1...3).map { "\(marker) \($0)" }
            let pair = "For tomorrow, \(labels[0]) collect tickets, \(labels[1]) print maps"
            #expect(SpokenLists.layout(pair) == nil)
            let list = pair + ", and \(labels[2]) check trains"
            let result = SpokenLists.layout(list)?.write(after: "") { text, _, _ in text }
            #expect(result?.split(separator: "\n").count == 4)
            #expect(result?.contains("and") == false)
        }
    }
}
