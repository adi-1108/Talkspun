import Foundation
import TalkspunModel

/// Every finished dictation and imported file, in one SQLite file with a full-text index.
public final class TranscriptStore: TranscriptStoring, @unchecked Sendable {
    /// The file was written by a later version of Talkspun. It stays untouched.
    public struct NewerFormat: Error, LocalizedError {
        public var errorDescription: String? { "The transcript library was made by a newer version of Talkspun." }
    }

    private let url: URL
    private let lock = NSLock()
    private var database: Database?
    private var movedFile: URL?

    /// Where the old library went if it was damaged. Tell the user, because the library starts empty then.
    public var damagedFile: URL? { self.lock.withLock { self.movedFile } }

    public init(url: URL) throws {
        self.url = url
        try self.perform { _ in }
    }

    // MARK: Changes

    public func add(_ record: TranscriptRecord) throws {
        try self.perform { database in
            try database.transaction {
                try database.run("DELETE FROM transcripts WHERE id = ?", [.blob(record.id.data)])
                // Two records can have the same time, so the later one takes the next free microsecond.
                let wanted = Int64((record.date.timeIntervalSince1970 * 1_000_000).rounded())
                let position = try database.rows("""
                    SELECT CASE WHEN EXISTS (SELECT 1 FROM transcripts WHERE position = ?1)
                    THEN (SELECT min(position) + 1 FROM transcripts AS a WHERE position >= ?1
                          AND NOT EXISTS (SELECT 1 FROM transcripts WHERE position = a.position + 1)) ELSE ?1 END
                    """, [.int(wanted)]) { Int64($0.int(0)) }[0]
                try database.run("INSERT INTO transcripts VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", [
                    .int(position), .blob(record.id.data), .real(record.date.timeIntervalSince1970), .text(record.text),
                    .text(record.heard), .text(record.source.rawValue), .text(record.place), .init(record.bundleID),
                    .init(record.language), .real(record.audioSeconds), .real(record.latencyMilliseconds), .int(Int64(record.words)),
                ])
            }
        }
    }

    public func delete(_ ids: [UUID]) throws {
        try self.perform { database in
            try database.transaction {
                for id in ids { try database.run("DELETE FROM transcripts WHERE id = ?", [.blob(id.data)]) }
            }
            // Deleted words must not stay behind in the log file.
            try database.run("PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    public func deleteAll() throws {
        try self.perform { database in
            try database.transaction {
                try database.script("DROP TABLE search; DROP TABLE transcripts;" + Self.schema)
            }
            try database.run("VACUUM")
            try database.run("PRAGMA wal_checkpoint(TRUNCATE)")
        }
        // A damaged library that was set aside holds words too.
        try PrivateFile.removeMovedAside(self.url)
        self.lock.withLock { self.movedFile = nil }
    }

    // MARK: Reading

    public func search(_ query: String, limit: Int, offset: Int) throws -> [TranscriptRecord] {
        let (indexed, scanned) = Self.terms(of: query)
        var sql = "SELECT t.id, t.date, t.text, t.heard, t.source, t.place, t.bundle_id, t.language, t.audio_seconds, t.latency FROM "
        var values: [Database.Value] = []
        var conditions: [String] = []
        if !indexed.isEmpty {
            sql += "search JOIN transcripts AS t ON t.position = search.rowid"
            conditions.append("search MATCH ?")
            // Each word is a quoted prefix, so nothing in it can be read as an operator.
            values.append(.text(indexed.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"*" }.joined(separator: " ")))
        } else {
            sql += "transcripts AS t"
        }
        for word in scanned {
            conditions.append("instr(t.text || ' ' || t.place, ?) > 0")
            values.append(.text(word))
        }
        if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
        sql += " ORDER BY \(indexed.isEmpty ? "t.position" : "search.rowid") DESC LIMIT ? OFFSET ?"
        values += [.int(Int64(max(0, limit))), .int(Int64(max(0, offset)))]
        return try self.perform { database in
            try database.rows(sql, values) { row in
                TranscriptRecord(
                    id: UUID(data: row.blob(0)) ?? UUID(), date: Date(timeIntervalSince1970: row.real(1)), text: row.text(2),
                    heard: row.text(3), source: .init(rawValue: row.text(4)) ?? .dictation, place: row.text(5),
                    bundleID: row.isNull(6) ? nil : row.text(6), language: row.isNull(7) ? nil : row.text(7),
                    audioSeconds: row.real(8), latencyMilliseconds: row.real(9)
                )
            }
        }
    }

    /// The index knows words by their beginning. Emoji and symbols are not in it, and Chinese, Japanese or Thai text has no
    /// spaces to find the words by. Those parts of a query are looked up in the text itself.
    static func terms(of query: String) -> (indexed: [String], scanned: [String]) {
        var indexed: [String] = [], scanned: [String] = []
        for word in query.split(whereSeparator: \.isWhitespace).map(String.init) {
            let letters = word.unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }
            if letters.isEmpty || letters.contains(where: \.isWithoutSpaces) { scanned.append(word) } else { indexed.append(word) }
        }
        return (indexed, scanned)
    }

    /// Only dictations count. An imported recording is not something the user typed with their voice.
    public func stats(now: Date) throws -> UsageStats {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        // Midnights from the calendar, because a day can have 23 or 25 hours.
        let days = (-6...1).map { calendar.date(byAdding: .day, value: $0, to: today) ?? today }
        return try self.perform { database in
            var stats = UsageStats()
            stats.week = try zip(days, days.dropFirst()).map { start, end in
                try database.rows("""
                    SELECT ifnull(sum(words), 0) FROM transcripts WHERE source = 'dictation' AND position >= ? AND position < ?
                    """, [.int(start.microseconds), .int(end.microseconds)]) { $0.int(0) }[0]
            }
            stats.wordsToday = stats.week[6]
            let (words, spoken, seconds) = try database.rows("""
                SELECT ifnull(sum(words), 0), ifnull(sum(words) FILTER (WHERE audio_seconds > 0), 0), total(audio_seconds)
                FROM transcripts WHERE source = 'dictation'
                """) { ($0.int(0), $0.int(1), $0.real(2)) }[0]
            stats.wordsTotal = words
            // Less than a minute of speech says nothing about how fast somebody speaks.
            if seconds >= 60 { stats.wordsPerMinute = Int((Double(spoken) / seconds * 60).rounded()) }
            stats.medianLatencyMilliseconds = try database.rows("""
                WITH latest AS (SELECT latency FROM transcripts WHERE source = 'dictation' AND latency > 0 ORDER BY position DESC LIMIT 100),
                sorted AS (SELECT latency, row_number() OVER (ORDER BY latency) AS place, count(*) OVER () AS total FROM latest)
                SELECT avg(latency) FROM sorted WHERE place IN ((total + 1) / 2, (total + 2) / 2)
                """) { $0.isNull(0) ? nil : $0.real(0) }[0]
            return stats
        }
    }

    // MARK: The file

    private static let version = 1
    /// `position` is the time in microseconds. It is also the row number of the search index, so both give the newest first
    /// without sorting. Marks (M*) belong to words, or Hindi and Thai would fall apart into letters.
    private static let schema = """
        CREATE TABLE transcripts (
            position INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE, date REAL NOT NULL, text TEXT NOT NULL, heard TEXT NOT NULL,
            source TEXT NOT NULL, place TEXT NOT NULL, bundle_id TEXT, language TEXT, audio_seconds REAL NOT NULL,
            latency REAL NOT NULL, words INTEGER NOT NULL
        );
        CREATE INDEX usage ON transcripts (source, position, words, audio_seconds, latency);
        CREATE VIRTUAL TABLE search USING fts5(
            text, place, content = 'transcripts', content_rowid = 'position', prefix = '2 3',
            tokenize = "unicode61 remove_diacritics 2 categories 'L* M* N* Co'"
        );
        INSERT INTO search (search, rank) VALUES ('secure-delete', 1);
        CREATE TRIGGER transcript_added AFTER INSERT ON transcripts BEGIN
            INSERT INTO search (rowid, text, place) VALUES (new.position, new.text, new.place);
        END;
        CREATE TRIGGER transcript_deleted AFTER DELETE ON transcripts BEGIN
            INSERT INTO search (search, rowid, text, place) VALUES ('delete', old.position, old.text, old.place);
        END;
        """

    private func open() throws -> Database {
        if let database = self.database { return database }
        try PrivateFile.create(at: self.url)
        let database = try Database(url: self.url)
        let version = try database.rows("PRAGMA user_version") { $0.int(0) }[0]
        guard version <= Self.version else { throw NewerFormat() }
        try database.script("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA secure_delete = ON;")
        if version == 0 {
            try database.transaction { try database.script(Self.schema + "PRAGMA user_version = \(Self.version)") }
        }
        // Reads the table of contents and the newest rows, where most damage shows at once.
        _ = try database.rows("SELECT text, heard FROM transcripts ORDER BY position DESC LIMIT 100") { $0.text(0) }
        self.database = database
        return database
    }

    /// Runs one request. A broken search index is built again. A broken file is moved aside and the request runs on a new one,
    /// so the words that were just spoken are saved in any case.
    private func perform<Result>(_ work: (Database) throws -> Result) throws -> Result {
        try self.lock.withLock {
            do {
                return try work(self.open())
            } catch let error as DatabaseError where error.isDamage {
                if error.isIndexDamage, let database = self.database, (try? database.run("INSERT INTO search (search) VALUES ('rebuild')")) != nil,
                   let result = try? work(database) { return result }
                self.database = nil
                self.movedFile = try PrivateFile.moveAside(self.url, companions: ["-wal", "-shm"])
                NSLog("Talkspun: the transcript library was damaged and is now %@.", self.movedFile?.lastPathComponent ?? "")
                return try work(self.open())
            }
        }
    }
}

private extension UUID {
    var data: Data { withUnsafeBytes(of: self.uuid) { Data($0) } }

    init?(data: Data) {
        guard data.count == 16 else { return nil }
        self.init(uuid: data.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
    }
}

private extension Date {
    var microseconds: Int64 { Int64((self.timeIntervalSince1970 * 1_000_000).rounded()) }
}

private extension Unicode.Scalar {
    /// Chinese, Japanese, Thai, Lao, Burmese and Khmer.
    var isWithoutSpaces: Bool {
        switch self.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: true
        default: false
        }
    }
}
