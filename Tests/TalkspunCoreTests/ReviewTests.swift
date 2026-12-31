import Foundation
import TalkspunModel
import Testing
@testable import TalkspunCore

struct ReviewTests {
    private let finisher = TextFinisher()

    private func finish(_ text: String, entries: [VocabularyEntry] = [], cleanup: Bool = false,
                        app: String = "") -> String {
        var preferences = Preferences()
        preferences.cleanup = cleanup
        preferences.spokenSymbols = cleanup
        return self.finisher.finish(text, language: "en", destination: Destination(appName: app),
                                    vocabulary: entries, preferences: preferences)
    }

    @Test func leaveShortcutsAndOrdinaryWordsAlone() {
        let shortcuts = [("omw", "On my way"), ("brb", "Be right back"), ("ty", "Thank you")]
            .map { VocabularyEntry(spoken: [$0.0], written: $0.1) }
        #expect(shortcuts.allSatisfy { !$0.isNameCandidate })
        let entries = shortcuts + ["Dropbox", "Tailwind", "OneNote", "Salesforce", "Basecamp", "Workday",
            "Clearpath", "StandUp", "Best Buy", "Talkspun", "Gianna", "Skipper", "Chatter", "Planter", "Latta",
            "Workflows", "Storeys", "Citiez", "Companiez", "Cheater", "Wanda"].map { VocabularyEntry(written: $0) }
        for text in ["I'm on my way to the office", "I'll be right back", "I said thank you", "put it in the drop box",
                     "a nice tail wind", "one note", "sales force", "base camp", "work day", "clear path", "stand up now",
                     "the best buy I have made", "talk spun", "I'm gonna send it", "We skipped", "They chatted",
                     "I wanna try a latte", "We planned a workflow", "stories cities companies cheaper"] {
            #expect(finish(text, entries: entries) == text)
        }
        #expect(finish("omw", entries: entries) == "On my way")
        #expect(finish("Use Drop Box", entries: entries) == "Use Dropbox")
        #expect(finish("try talk spun", entries: [.init(spoken: ["talk spun"], written: "Talkspun")]) == "try Talkspun")
    }

    @Test func similarNamesAndContractions() {
        for (heard, written) in [("Catherine", "Kathryn"), ("Steven", "Stephen"),
                                 ("Arjun Meta", "Arjun Mehta"), ("Cloudflair", "Cloudflare"), ("Zero da", "Zerodha"),
                                 ("open ai", "OpenAI"), ("Try Open AI", "Try OpenAI")] {
            let name = written.replacingOccurrences(of: "Try ", with: "")
            #expect(finish(heard, entries: [.init(written: name)]) == written)
        }
        for (heard, name) in [("Rowan Kulkarni", "Rohan Kulkarni"), ("Anika", "Anita"), ("Marya", "Marta"), ("Bryant", "Bryan")] {
            #expect(finish(heard, entries: [.init(written: name)]) == heard)
        }
        for mark in ["'", "’"] {
            #expect(finish("zeroda hasn\(mark)t called back", entries: [.init(written: "Hasan"), .init(written: "Zerodha")])
                    == "Zerodha hasn\(mark)t called back")
        }
    }

    @Test func noCommandInProse() {
        for text in [
            "They launched a whole new line.", "With their new line, sales went up", "New line manager starts Monday",
            "Delete that new paragraph, it feels repetitive.", "In Python, new line characters are written as backslash n.",
            "If you press enter, new line gets added automatically.", "She said, new line formatting is broken",
            "Point one percent, point two percent", "Point one mg in the morning, point two mg at night",
            "Step one is done, step two is next", "Number one is Tom, number two is Ann.",
            "First name, second name, third name", "First quarter was slow. Second quarter was better. Third quarter was great.",
            "The bullet missed. Bullet fragments were found. Bullet casings too.",
            "Bullet point spacing looks off in dark mode.", "Wait, bullet point two is missing from the deck.",
        ] {
            #expect(finish(text) == text)
        }
    }

    @Test func commandsInItems() {
        for (text, expected) in [
            ("bullet point do this bullet point do that bullet point sleep", "- Do this\n- Do that\n- Sleep"),
            ("bullet point call me at one bullet point buy bread", "- Call me at one\n- Buy bread"),
            ("Number one, lunch at 1. Number two, dinner at 6. Number three, sleep.", "1. Lunch at 1\n2. Dinner at 6\n3. Sleep"),
            ("Number one meet at three, no, four. Number two bring the notes.", "1. Meet at four\n2. Bring the notes"),
            ("Step one open page 1. Step two read paragraph 2.", "1. Open page 1\n2. Read paragraph 2"),
            ("Number one buy two, three, or four boxes. Number two check the label.", "1. Buy two, three, or four boxes\n2. Check the label"),
            ("Number one, 123 Main Street, new line, San Francisco. Number two, confirm zip code.", "1. 123 Main Street\nSan Francisco\n2. Confirm zip code"),
            ("New paragraph Number one tests pass. Number two build is green.", "\n\n1. Tests pass\n2. Build is green."),
            ("New paragraph Bullet point tests pass.", "\n\n- Tests pass"),
            ("new line new line Please see", "\n\nPlease see."),
            ("Number one, milk. New line. Number two, eggs.", "1. Milk\n2. Eggs"),
            ("Note to self: new line Call the insurance company", "Note to self:\nCall the insurance company."),
            ("Wait — new line Try again.", "Wait —\nTry again."),
            ("Hi Sarah, new line Please call. New line Best, new line Sam", "Hi Sarah,\nPlease call.\nBest,\nSam."),
            ("He said “fine.” New line Try again.", "He said “fine.”\nTry again."),
            ("Bullet point milk bullet point bullet point tea bullet point", "- Milk\n- Tea"),
            ("Bullet point The Pragmatic Programmer. Bullet point Dune.", "- The Pragmatic Programmer\n- Dune"),
        ] {
            #expect(finish(text, cleanup: true) == expected, "\(text)")
        }
    }

    @Test func savedPhrasesWinOverCommands() {
        for phrase in ["new paragraph", "dash", "bullet point"] {
            let rule = VocabularyEntry(spoken: [phrase], written: "divider")
            #expect(finish("\(phrase), milk, \(phrase), eggs", entries: [rule]) == "divider, milk, divider, eggs")
        }
    }

    @Test func terminalBreaks() {
        for app in ["Terminal", "cmux", "Rio"] {
            #expect(finish("One.\n\nTwo.", app: app) == "One. Two.")
            #expect(finish("One. New line. Two.", app: app) == "One.\nTwo.")
        }
        for app in ["Hyperdrive", "Shellfish", "Mail"] {
            #expect(finish("One.\n\nTwo.", app: app) == "One.\n\nTwo.")
        }
    }
}

extension ReviewTests {
    @Test func modernAndInflectedWords() {
        for word in ["gonna", "wanna", "latte", "workflow", "planned", "skipped", "chatted", "stories",
                     "cities", "companies", "cheaper", "happiest", "married", "planning", "biggest", "bigger"] {
            #expect(EnglishWords.contains(word), "\(word)")
        }
        #expect(!EnglishWords.contains("catherine"))
        #expect(EnglishWords.isName("steven"))
        #expect(finish("zero da", entries: [.init(written: "Zerodha")], cleanup: true) != "Zerodha.")
    }

    @Test func oneItemCanCrossAWindow() {
        let gap = SpeechGap(left: nil, right: nil, duration: 50)
        let draft = [SpeechPass.Piece(text: "blue", start: 23.9, end: 24.2),
                     SpeechPass.Piece(text: "sky", start: 24.3, end: 24.6)]
        let all = gap.missing(in: draft, within: 0..<24) + gap.missing(in: draft, within: 24..<48)
        #expect(all.map(\.text) == ["blue", "sky"])
    }
}

extension ReviewTests {
    @Test func capitalLettersInProseDoNotSignalNames() {
        let entries = ["Hasan", "Stephen", "Marta"].map { VocabularyEntry(written: $0) }
        for sentence in ["THAT HAS AN ODD RING", "STEPHEN WAS LATE", "I met Martha yesterday", "WHO IS MARTHA?"] {
            #expect(finish(sentence, entries: entries) == sentence)
        }
        #expect(finish("Try Razorpe", entries: [.init(written: "Razorpay")]) == "Try Razorpay")
    }
}

extension ReviewTests {
    @Test func lowercaseCommandsSupplyTheirOwnBoundary() {
        #expect(finish("new paragraph number one red number two blue") == "\n\n1. Red\n2. Blue")
        #expect(finish("new line bullet point fresh bread") == "\n- Fresh bread")
        #expect(finish("new line number one priority") == "new line number one priority")
    }
}

extension ReviewTests {
    @Test func taughtNamesOverrideAutomaticMatching() {
        let rule = VocabularyEntry(spoken: ["Vikram Roy"], written: "Vikram Rao")
        let entries = [rule, VocabularyEntry(written: "Vikram Ray")]
        #expect(finish("Ask Vikram Roy and Vikram Rai", entries: entries) == "Ask Vikram Rao and Vikram Rai")
    }

    @Test func proseGuardsApplyAcrossRepeatedBreaks() {
        for text in ["Tab, new line, space, new line, and comma.",
                     "New stock, new line, new look. Same shop, new line, same hours.",
                     "Use a new line or a tab and a new line or a space."] {
            #expect(finish(text) == text)
        }
        #expect(finish("Hi Jo, new line thanks for coming.", cleanup: true) == "Hi Jo,\nThanks for coming.")
    }
}
