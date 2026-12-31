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
        let entries = Self.names.map { VocabularyEntry(written: $0) }
        let finisher = TextFinisher()
        var preferences = Preferences(), count = 0, changes = [String]()
        preferences.cleanup = false
        preferences.spokenSymbols = false
        for file in ["held-out", "unseen"] {
            let examples = try String(contentsOf: root.appending(path: "bench/cleanup/\(file).tsv"), encoding: .utf8)
            for line in examples.split(separator: "\n") {
                let text = String(try #require(line.split(separator: "\t").last))
                let result = finisher.finish(text, language: "en", destination: Destination(), vocabulary: entries, preferences: preferences)
                count += 1
                if text != result { changes.append("\(text) → \(result)") }
            }
        }
        #expect(count >= 3500)
        #expect(changes.isEmpty, "\(changes.count) of \(count): \(changes.prefix(10))")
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
        #expect(preferences.automaticMatching)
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
