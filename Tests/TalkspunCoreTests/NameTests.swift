import Foundation
import TalkspunModel
import Testing
@testable import TalkspunCore

struct NameTests {
    private static let names = [
        "Talkspun", "Kaveri Nair", "Zerodha", "Marigold Lane", "Sunfold", "May", "Will", "Rivermint",
        "Harshita", "Vendora", "Lovell", "Neelima", "Neela Shah", "Calder", "Juni Park", "Café Odlet",
        "Sendr", "Kloud", "Everly", "Rainfield", "Mark", "Bookleaf", "Clearpath", "Red Finch",
        "Anika Desai", "Doorstep Labs", "Pranavi", "Mira Vale", "Tessell", "Nila Ray", "Cedar Avenue", "Aruna",
        "Quillbox", "Piper Grove", "Clarity Works", "Meridian", "Zinnia", "Northwind", "Daylight Studio", "Aster Hill",
    ]

    @Test func cleanEnglishStaysAsWritten() throws {
        let root = TextTests.fixture.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let products = [
            "Stripe", "Notion", "Linear", "Canva", "Slack", "Vercel", "Claude", "Cursor", "Figma", "Zoom", "Loom",
            "Asana", "Supabase", "Airtable", "Klaviyo", "OpenAI", "Shopify", "Razorpay", "HubSpot", "Anthropic",
        ]
        let entries = (Self.names + products).map { VocabularyEntry(written: $0) }
        let finisher = TextFinisher()
        var preferences = Preferences(), count = 0, changes = [String]()
        preferences.cleanup = false
        preferences.spokenSymbols = false
        func check(_ text: String) {
            let result = finisher.finish(text, language: "en", destination: Destination(), vocabulary: entries, preferences: preferences)
            count += 1
            if text != result { changes.append("\(text) → \(result)") }
        }
        for file in ["held-out", "unseen"] {
            let examples = try String(contentsOf: root.appending(path: "bench/cleanup/\(file).tsv"), encoding: .utf8)
            for line in examples.split(separator: "\n") {
                let text = String(try #require(line.split(separator: "\t").last))
                check(text)
            }
        }
        #expect(count >= 3500)
        check("The website and email work online. My laptop has a podcast app, an inbox and a login.")
        check("The smartphone blog reviews software for the startup dashboard.")
        // Public audio sets are optional in a fresh checkout.
        struct Reference: Decodable { let text: String }
        let decoder = JSONDecoder()
        for set in ["conversation", "disfluency", "test-clean", "test-other"] {
            let url = root.appending(path: "bench/data/\(set).jsonl")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
                check(try decoder.decode(Reference.self, from: Data(line.utf8)).text)
            }
        }
        #expect(changes.isEmpty, "\(changes.count) of \(count): \(changes.prefix(10))")
    }

    @Test func currentWordsAreNotMisspelledNames() {
        let matcher = NameMatcher(["Websire", "Emall", "Invox", "Podcost", "Lapton", "Startop"].map { VocabularyEntry(written: $0) })
        let note = "Visit the website, email the startup and find the podcast in the inbox on my laptop."
        #expect(matcher.apply(to: note, keeping: []) == note)
    }

    @Test func distinctGivenNamesAndSpellingVariants() {
        for (saved, heard) in [
            ("Aditya", "Aditi and Adithi"), ("Kaveri Nair", "Kavita Nair and Kavitha Nair"),
            ("Caroline", "Carolyn"), ("Christian", "Christine"), ("Kiran", "Karan"), ("Meena", "Meenu"),
            ("Devaki", "Devika"), ("Rohan", "Ruhan"), ("Martin", "Martine"), ("Justin", "Justine"), ("Maria", "Mara"),
        ] {
            let matcher = NameMatcher([VocabularyEntry(written: saved)])
            let text = "Ask \(heard) for a copy."
            #expect(matcher.apply(to: text, keeping: []) == text)
        }
        for (saved, heard) in [
            ("Catherine", "Kathryn"), ("Stephen", "Steven"), ("Siddharth", "Sidharth"), ("Shreya", "Shreeya"),
            ("Hasan", "Hassan"), ("Hannah", "Hanna"), ("Grafana", "Grafanna"), ("Zomato", "Zomatto"),
            ("Ananya", "Anannya"), ("Razorpay", "Razerpay"), ("Rishabh", "Rishab"), ("Siddharth", "Siddhart"),
            ("Zerodha", "Zerodah"), ("Airtable", "Airtabel"), ("Asana", "Assana"),
            ("Supabase", "Supa base"), ("Cloudflare", "Cloud flare"),
        ] {
            let matcher = NameMatcher([VocabularyEntry(written: saved)])
            #expect(matcher.apply(to: "Ask \(heard) today.", keeping: []) == "Ask \(saved) today.")
        }
    }

    @Test func aNameCanStandAlone() {
        let entries = [VocabularyEntry(written: "Kaveri Nair"), VocabularyEntry(written: "Zerodha")]
        var preferences = Preferences()
        preferences.cleanup = false
        for (heard, expected) in [("Kavery Nayar", "Kaveri Nair"), ("zeroda", "Zerodha")] {
            let result = TextFinisher().finish(heard, language: nil, destination: Destination(), vocabulary: entries, preferences: preferences)
            #expect(result == expected)
        }
    }

    @Test func exactRulesStillWorkWithMatchingOff() {
        let entries = [VocabularyEntry(spoken: ["tock spool"], written: "Talkspun")]
        var preferences = Preferences()
        preferences.automaticMatching = false
        preferences.cleanup = false
        let result = TextFinisher().finish("Talkspan and tock spool", language: "en", destination: Destination(),
                                           vocabulary: entries, preferences: preferences)
        #expect(result == "Talkspan and Talkspun")
    }

    @Test func savedSpellingsReachAddressesAndCode() {
        let entries = [
            VocabularyEntry(spoken: ["talkspin"], written: "Talkspun"), VocabularyEntry(spoken: ["attract"], written: "attractor"),
            VocabularyEntry(spoken: ["node.js"], written: "Node.js"), VocabularyEntry(spoken: ["ci/cd"], written: "CI/CD"),
        ]
        var preferences = Preferences()
        preferences.cleanup = false
        for (heard, expected) in [
            ("Go to Talkspin.app and download it.", "Go to Talkspun.app and download it."),
            ("Write to maria@attract.example today.", "Write to maria@attractor.example today."),
            ("We use node.js and ci/cd (with talkspin).", "We use Node.js and CI/CD (with Talkspun)."),
        ] {
            let result = TextFinisher().finish(heard, language: "en", destination: Destination(), vocabulary: entries, preferences: preferences)
            #expect(result == expected)
        }
    }

    @Test func spellingOnlyEntriesAndOldFiles() throws {
        let old = #"[{"id":"BBAA7025-0DBF-4EF6-99B9-AD59D273340E","written":"Talkspun","spoken":["talk spun"],"caseSensitive":false}]"#
        let entries = try JSONDecoder().decode([VocabularyEntry].self, from: Data(old.utf8))
        #expect(entries.first?.spoken == ["talk spun"])
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = VocabularyStore(url: url)
        let saved = try store.save(entries + [VocabularyEntry(written: " Zerodha ")])
        #expect(saved.last?.spoken == [] && saved.last?.written == "Zerodha")
        #expect(store.load() == saved)
        #expect(throws: VocabularyStore.Problem.self) { try store.save([VocabularyEntry(written: "  ")]) }
        #expect(throws: VocabularyStore.Problem.self) { try store.save(saved + [VocabularyEntry(written: "zerodha")]) }
        var preferences = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(preferences.automaticMatching && !preferences.accurate)
        preferences.accurate = true
        preferences.automaticMatching = false
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)) == preferences)
    }

    @Test func namesHaveFirstChoiceOfSpeechHints() {
        let entries = [VocabularyEntry(written: "\n"), VocabularyEntry(written: "Warm wishes from the garden team"),
                       VocabularyEntry(written: "Talkspun"), VocabularyEntry(written: "talkspun")]
        let hints = TinySpeech.hints(for: (entries.map(\.written) + Self.names))
        #expect(hints.count == 32)
        #expect(hints == Array(Self.names.prefix(32)))
    }

    #if !DEBUG
    @Test func matchingTime() {
        let names = ["", " Hill", " Park", " House", " Road"].flatMap { suffix in
            Self.names.map { VocabularyEntry(written: $0 + suffix) }
        }
        let line = "Please ask Kavery Nayar to send the updated notes today. We can review the new design after lunch with Talkspan."
        let heard = Array(repeating: line, count: 5).joined(separator: " ")
        #expect(heard.split(separator: " ").count == 100 && names.count == 200)
        let finisher = TextFinisher()
        func time(_ enabled: Bool) -> Double {
            var preferences = Preferences()
            preferences.automaticMatching = enabled
            func finish() -> String {
                finisher.finish(heard, language: "en", destination: Destination(), vocabulary: names, preferences: preferences)
            }
            #expect(finish().contains("Talkspun") == enabled)
            let start = ContinuousClock.now
            for _ in 0..<200 { _ = finish() }
            return Double((ContinuousClock.now - start) / .microseconds(200))
        }
        let off = time(false), on = time(true)
        print("200 names, 100 words: \(off) µs off, \(on) µs on, \(on - off) µs added")
    }
    #endif
}

extension NameTests {
    @Test func compareEachPartOfAPersonsName() {
        for (saved, heard) in [
            ("Rohan", "Rehan"), ("Rashmi", "Reshma"), ("Farhan", "Farheen"), ("Sohail", "Sahil"),
            ("Andrea", "Andrey"), ("Diana", "Dina"), ("Alicia", "Alisha"), ("Karuna", "Karina"),
            ("Vikram Rao", "Vikram Rai"), ("Arjun Nair", "Arjun Naik"), ("David Chen", "David Chan"),
            ("Patel", "Patil"), ("Siobhan Kelleher", "Shavon Kelleher"), ("Jay", "Jai"),
            ("Priya Noren", "Priya Narin"), ("Andrea", "Andrua"),
            ("Sarah Wallace", "Sarah Williams"), ("James Robinson", "James Robertson"),
            ("Nilesh Patel", "Nitesh Patel"), ("Rakesh Nair", "Ritesh Nair"),
        ] {
            let matcher = NameMatcher([VocabularyEntry(written: saved)])
            #expect(matcher.apply(to: heard, keeping: []) == heard)
        }
        for (saved, heard) in [("Isha", "Eesha"), ("Eesha", "Isha"), ("Anjali", "Anjalee"),
                               ("Rohan Kulkarni", "Rohan Kulkarny"), ("Arjun Mehta", "Arjun Meta")] {
            let matcher = NameMatcher([VocabularyEntry(written: saved)])
            #expect(matcher.apply(to: heard, keeping: []) == saved)
        }
    }
}
