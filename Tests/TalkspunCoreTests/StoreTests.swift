import Foundation
import TalkspunModel
import SQLite3
import Testing
@testable import TalkspunCore

// The library, the preferences and the vocabulary on disk: search, numbers, deleting for real, and damaged files.

/// A folder that disappears with the test.
private final class Folder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("talkspun-store-\(UUID().uuidString)")
    var library: URL { self.url.appendingPathComponent("transcripts.sqlite") }
    var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: self.url.path)) ?? [] }
    deinit { try? FileManager.default.removeItem(at: self.url) }

    func mode(_ name: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: self.url.appendingPathComponent(name).path)[.posixPermissions] as? Int
    }
}

private func record(_ text: String, at seconds: Double = 0, place: String = "Notes", source: TranscriptRecord.Source = .dictation,
                    audio: Double = 2, latency: Double = 80) -> TranscriptRecord {
    TranscriptRecord(date: Date(timeIntervalSince1970: 1_800_000_000 + seconds), text: text, heard: text, source: source, place: place,
                     audioSeconds: audio, latencyMilliseconds: latency)
}

struct StoreTranscriptTests {
    private let folder = Folder()

    @Test func searchFindsWordsOnDifferentLines() throws {
        let store = try TranscriptStore(url: self.folder.library)
        let list = record("For the garden:\n- Shovel\n- Seeds\n- Gloves")
        try store.add(list)
        #expect(try store.search("seeds gloves", limit: 5, offset: 0) == [list])
    }

    @Test func keepsEveryField() throws {
        let store = try TranscriptStore(url: self.folder.library)
        var full = record("Grüße an Zoë 🔥\nZeile zwei", at: 0.123456)
        full.heard = "grüße an zoë"
        full.source = .file
        full.bundleID = "com.example.app"
        full.language = "fr-de"
        let bare = record("Second", at: 5)
        try store.add(full)
        try store.add(bare)
        #expect(try TranscriptStore(url: self.folder.library).search("", limit: 10, offset: 0) == [bare, full])
        #expect(store.damagedFile == nil)
    }

    @Test func addingTheSameRecordAgainReplacesIt() throws {
        let store = try TranscriptStore(url: self.folder.library)
        var one = record("first try")
        try store.add(one)
        one.text = "second attempt"
        try store.add(one)
        #expect(try store.search("", limit: 10, offset: 0) == [one])
        #expect(try store.search("try", limit: 10, offset: 0).isEmpty)
    }

    @Test func newestFirstEvenAtTheSameMoment() throws {
        let store = try TranscriptStore(url: self.folder.library)
        for name in ["a", "b", "c"] { try store.add(record("same \(name)")) }
        try store.add(record("same old", at: -10))
        #expect(try store.search("same", limit: 10, offset: 0).map(\.text) == ["same c", "same b", "same a", "same old"])
        #expect(try store.search("", limit: 2, offset: 1).map(\.text) == ["same b", "same a"])
    }

    @Test(arguments: [
        ("budget", 1), ("BUDG", 1), ("review budget", 1), ("budget review", 1), ("budget lunch", 0), ("slack", 2), ("budget slack", 1),
        ("jose", 1), ("José", 1), ("resume", 1), ("don't", 1), ("dont", 0), ("\"budget", 1), ("budget OR lunch", 0), ("NOT budget", 0),
        ("text:budget", 0), ("bud*", 1), ("(budget", 1), ("50%", 1), ("%", 1), ("🔥", 1), ("हिन्दी", 1), ("हिन", 1), ("会議", 1), ("ประชุม", 1),
        ("  ", 8), ("- -", 0), ("review-budget", 0), ("udget", 0),
    ]) func finds(query: String, count: Int) throws {
        let store = try TranscriptStore(url: self.folder.library)
        for (index, text) in [
            "The budget review is tomorrow", "Lunch with José, bring the résumé", "I don't know", "It is 50% done 🔥", "मुझे हिन्दी पसंद है",
            "明日の会議は三時です", "มีประชุมพรุ่งนี้",
        ].enumerated() {
            try store.add(record(text, at: Double(index), place: index == 0 ? "Slack" : "Notes"))
        }
        try store.add(record("Ping me", at: 20, place: "Slack"))
        #expect(try store.search(query, limit: 50, offset: 0).count == count)
    }

    @Test func deletedWordsAreGoneFromTheDisk() throws {
        let store = try TranscriptStore(url: self.folder.library)
        let secret = record("the word is xylophonesecret")
        for index in 0..<50 { try store.add(record("filler text number \(index)", at: Double(index))) }
        try store.add(secret)
        func onDisk(_ word: String) throws -> Bool {
            try self.folder.names.contains { name in
                try Data(contentsOf: self.folder.url.appendingPathComponent(name)).range(of: Data(word.utf8)) != nil
            }
        }
        #expect(try onDisk("xylophonesecret"))
        try store.delete([secret.id, UUID()])
        #expect(try !onDisk("xylophonesecret"))
        #expect(try store.search("xylophonesecret", limit: 10, offset: 0).isEmpty)
        #expect(try store.search("filler", limit: 100, offset: 0).count == 50)
        try store.deleteAll()
        #expect(try !onDisk("filler"))
        try store.add(record("still works"))
        #expect(try store.search("still", limit: 10, offset: 0).count == 1)
    }

    @Test func countsWordsBySpeechAndDay() throws {
        let store = try TranscriptStore(url: self.folder.library)
        #expect(try store.stats(now: .now) == UsageStats())
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2027, month: 3, day: 30, hour: 15))!
        func add(_ words: Int, daysAgo: Int, hour: Int = 0, source: TranscriptRecord.Source = .dictation, audio: Double = 30, latency: Double) throws {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
            try store.add(TranscriptRecord(date: calendar.date(byAdding: .hour, value: hour, to: day)!, text: Array(repeating: "word", count: words).joined(separator: " "),
                                           heard: "", source: source, audioSeconds: audio, latencyMilliseconds: latency))
        }
        try add(50, daysAgo: 0, latency: 100)
        #expect(try store.stats(now: now).wordsPerMinute == nil) // half a minute is not enough
        try add(40, daysAgo: 0, hour: 14, latency: 300)
        try add(60, daysAgo: 1, hour: 23, latency: 200)
        try add(10, daysAgo: 6, latency: 400)
        try add(5, daysAgo: 7, hour: 23, audio: 0, latency: 0)
        try add(900, daysAgo: 0, source: .file, latency: 9000)
        #expect(try store.stats(now: now) == UsageStats(wordsToday: 90, wordsTotal: 165, week: [10, 0, 0, 0, 0, 60, 90], wordsPerMinute: 80,
                                                        medianLatencyMilliseconds: 250))
    }

    @Test func onlyTheUserCanReadTheFiles() throws {
        let store = try TranscriptStore(url: self.folder.library)
        try store.add(record("private"))
        #expect(self.folder.names.count == 3)
        for name in self.folder.names { #expect(try self.folder.mode(name) == 0o600, "\(name)") }
        #expect(try self.folder.mode("") == 0o700)
        // A file that a backup brought back with other rights.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: self.folder.library.path)
        _ = try TranscriptStore(url: self.folder.library)
        #expect(try self.folder.mode("transcripts.sqlite") == 0o600)
    }

    @Test func twoConnectionsShareOneFile() throws {
        let app = try TranscriptStore(url: self.folder.library), tool = try TranscriptStore(url: self.folder.library)
        try app.add(record("from the app"))
        try tool.add(record("from the tool"))
        #expect(try app.search("from", limit: 10, offset: 0).count == 2)
        #expect(try tool.stats(now: .now).wordsTotal == 6)
    }

    @Test func damagedFileIsMovedAsideAndNewWordsAreSaved() throws {
        let garbage = Data((0..<20000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try PrivateFile.write(garbage, to: self.folder.library)
        let store = try TranscriptStore(url: self.folder.library)
        let moved = try #require(store.damagedFile)
        #expect(try Data(contentsOf: moved) == garbage)
        #expect(moved.lastPathComponent.hasPrefix("transcripts damaged 20"))
        try store.add(record("after the damage"))
        #expect(try store.search("damage", limit: 10, offset: 0).count == 1)
    }

    @Test func deletingEverythingAlsoDeletesDamagedLibraries() throws {
        try PrivateFile.write(Data(repeating: 7, count: 20000), to: self.folder.library)
        let store = try TranscriptStore(url: self.folder.library)
        try store.add(record("new"))
        #expect(self.folder.names.contains { $0.contains("damaged") })
        try store.deleteAll()
        #expect(!self.folder.names.contains { $0.contains("damaged") })
        #expect(store.damagedFile == nil)
        #expect(try store.search("", limit: 10, offset: 0).isEmpty)
    }

    @Test func damageBehindTheFirstPageKeepsTheNewWords() throws {
        let store = try TranscriptStore(url: self.folder.library)
        for index in 0..<400 { try store.add(record("entry \(index) " + String(repeating: "lorem ", count: 40), at: Double(index))) }
        try store.delete([]) // writes the log back into the file
        // The file still opens as a database, only its content is gone.
        let file = try FileHandle(forWritingTo: self.folder.library)
        let size = try file.seekToEnd()
        try file.seek(toOffset: 4096)
        try file.write(contentsOf: Data(repeating: 0xA5, count: Int(size) - 4096))
        try file.close()
        let fresh = try TranscriptStore(url: self.folder.library)
        try fresh.add(record("said after the damage", at: 9999))
        #expect(try fresh.search("said", limit: 10, offset: 0).map(\.text) == ["said after the damage"])
        #expect(fresh.damagedFile != nil)
        #expect(self.folder.names.contains { $0.contains("damaged") })
    }

    @Test func brokenIndexIsBuiltAgain() throws {
        let store = try TranscriptStore(url: self.folder.library)
        for index in 0..<20 { try store.add(record("entry \(index)", at: Double(index))) }
        // Only the command line tool may write to the tables behind a search index.
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        tool.arguments = [self.folder.library.path, ".dbconfig defensive off", "UPDATE search_data SET block = x'00ff00ff00ff00ff' WHERE id > 10"]
        try tool.run()
        tool.waitUntilExit()
        #expect(tool.terminationStatus == 0)
        let fresh = try TranscriptStore(url: self.folder.library)
        #expect(try fresh.search("entry", limit: 100, offset: 0).count == 20)
        #expect(fresh.damagedFile == nil)
    }

    @Test func aNewerFormatStaysUntouched() throws {
        _ = try TranscriptStore(url: self.folder.library)
        try Database(url: self.folder.library).run("PRAGMA user_version = 99")
        #expect(throws: TranscriptStore.NewerFormat.self) { try TranscriptStore(url: self.folder.library) }
        #expect(!self.folder.names.contains { $0.contains("damaged") })
    }

    @Test func manyThreadsAtOnce() async throws {
        let store = try TranscriptStore(url: self.folder.library)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask {
                    try store.add(record("parallel \(index)", at: Double(index % 7)))
                    _ = try store.search("para", limit: 5, offset: 0)
                }
            }
            try await group.waitForAll()
        }
        #expect(try store.search("parallel", limit: 500, offset: 0).count == 200)
    }
}

struct StoreSettingsTests {
    private let folder = Folder()
    private var file: URL { self.folder.url.appendingPathComponent("settings.json") }

    @Test func preferencesComeBack() throws {
        let store = PreferencesStore(url: self.file)
        #expect(store.load() == Preferences())
        var changed = Preferences()
        changed.lists = false
        changed.cleanup = false
        changed.packs = ["fr-de", "en-ru-uk"]
        changed.microphoneID = "usb"
        try store.save(changed)
        #expect(PreferencesStore(url: self.file).load() == changed)
        #expect(try self.folder.mode("settings.json") == 0o600)
        #expect(self.folder.names == ["settings.json"])
    }

    @Test func unknownMissingAndWrongKeysAreFine() throws {
        try PrivateFile.write(Data(#"{"cleanup": false, "sounds": "loud", "madeUp": [1, 2]}"#.utf8), to: self.file)
        var expected = Preferences()
        #expect(expected.lists)
        expected.cleanup = false
        #expect(PreferencesStore(url: self.file).load() == expected)
    }

    @Test func damagedPreferencesAreKeptUnderAnotherName() throws {
        try PrivateFile.write(Data(#"{"cleanup": fal"#.utf8), to: self.file)
        #expect(PreferencesStore(url: self.file).load() == Preferences())
        #expect(self.folder.names.count == 1 && self.folder.names[0].hasPrefix("settings damaged"))
    }

    @Test func vocabularyIsTidiedAndChecked() throws {
        let store = VocabularyStore(url: self.file)
        #expect(store.load().isEmpty)
        let entries = [
            VocabularyEntry(spoken: [" talk spun ", "", "talks pun"], written: " Talkspun "),
            VocabularyEntry(spoken: ["my break"], written: "\n"),
            VocabularyEntry(spoken: ["us"], written: "U.S.", caseSensitive: true),
            VocabularyEntry(spoken: ["US"], written: "United States", caseSensitive: true),
        ]
        let saved = try store.save(entries)
        #expect(saved[0].spoken == ["talk spun", "talks pun"] && saved[0].written == "Talkspun" && saved[1].written == "\n")
        #expect(VocabularyStore(url: self.file).load() == saved)

        func problem(_ entries: VocabularyEntry...) -> VocabularyStore.Problem? {
            do { try store.save(entries) } catch { return error as? VocabularyStore.Problem }
            return nil
        }
        #expect(problem(VocabularyEntry(spoken: [" "], written: "x")) == .nothingSpoken)
        #expect(problem(VocabularyEntry(spoken: ["x"], written: "")) == .nothingWritten)
        #expect(problem(VocabularyEntry(spoken: ["a", "A"], written: "x")) == .duplicate("A"))
        #expect(problem(VocabularyEntry(spoken: ["a"], written: "x", caseSensitive: true), VocabularyEntry(spoken: ["A"], written: "y")) == .duplicate("A"))
        #expect(VocabularyStore(url: self.file).load() == saved) // nothing was overwritten
    }
}

/// Run with TALKSPUN_MEASURE=1 in a release build for real numbers.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TALKSPUN_MEASURE"] != nil)) func storeWithAHundredThousandRows() throws {
    let folder = Folder()
    let store = try TranscriptStore(url: folder.library)
    let words = (0..<4000).map { index in String((0..<(3 + index % 7)).map { "abcdefghijklmnopqrstuvwxyz".map(\.self)[(index * 31 + $0 * 17 + index / 26) % 26] }) }
    var seed: UInt64 = 7
    func random(_ count: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1; return Int(seed >> 33) % count }
    let clock = ContinuousClock(), start = Date.now.addingTimeInterval(-100_000 * 300)
    let filling = try clock.measure {
        for index in 0..<100_000 {
            // Common words are far more common than rare ones, like in speech.
            let text = (0..<(5 + random(40))).map { _ in words[random(1 + random(words.count))] }.joined(separator: " ")
            try store.add(TranscriptRecord(date: start.addingTimeInterval(Double(index) * 300), text: text, heard: text, place: ["Slack", "Mail", "Notes"][index % 3],
                                           audioSeconds: 8, latencyMilliseconds: Double(50 + random(200))))
        }
    }
    func time(_ name: String, _ work: () throws -> Void) rethrows {
        let times = try (0..<20).map { _ in try clock.measure(work) }.sorted()
        print("\(name): median \(times[10]), slowest \(times[19])")
    }
    print("add: \(filling / 100_000) each, file \((try Data(contentsOf: folder.library)).count / 1_000_000) MB")
    try time("open") { _ = try TranscriptStore(url: folder.library) }
    try time("first page") { _ = try store.search("", limit: 50, offset: 0) }
    try time("one letter") { _ = try store.search("a", limit: 50, offset: 0) }
    try time("common word") { _ = try store.search(words[0], limit: 50, offset: 0) }
    try time("three words") { _ = try store.search("\(words[0]) \(words[1]) \(words[2])", limit: 50, offset: 0) }
    try time("rare word") { _ = try store.search(words[3999], limit: 50, offset: 0) }
    try time("no match") { _ = try store.search("zzzzqq", limit: 50, offset: 0) }
    try time("emoji, read from every row") { _ = try store.search("🔥", limit: 50, offset: 0) }
    try time("page 1000") { _ = try store.search("a", limit: 50, offset: 50_000) }
    try time("stats") { _ = try store.stats(now: .now) }
    let database = try Database(url: folder.library)
    try time("quick_check") { try database.run("PRAGMA quick_check(1)") }
    let one = try store.search("", limit: 1, offset: 5000)[0]
    print("delete one: \(try clock.measure { try store.delete([one.id]) }), delete all: \(try clock.measure { try store.deleteAll() })")
}
