import Foundation
import SQLite3

// A thin wrapper around one SQLite connection: open, run, read rows. Not thread-safe, the store above holds the lock.

struct DatabaseError: Error, LocalizedError {
    var code: Int32
    var message: String
    var errorDescription: String? { "The transcript library could not be read or saved: \(self.message)." }

    /// The file itself is broken, not only this request.
    var isDamage: Bool { [SQLITE_CORRUPT, SQLITE_NOTADB].contains(self.code & 0xFF) }
    /// Only the search index is broken. It can be built again from the transcripts.
    var isIndexDamage: Bool { self.code == SQLITE_CORRUPT | (1 << 8) } // SQLITE_CORRUPT_VTAB
}

final class Database {
    enum Value {
        case int(Int64), real(Double), text(String), blob(Data), null

        init(_ text: String?) { self = text.map(Value.text) ?? .null }
    }

    /// One row of a result. Columns count from zero.
    struct Row {
        fileprivate let statement: OpaquePointer

        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(self.statement, column) == SQLITE_NULL }
        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(self.statement, column)) }
        func real(_ column: Int32) -> Double { sqlite3_column_double(self.statement, column) }
        func text(_ column: Int32) -> String {
            guard let start = sqlite3_column_text(self.statement, column) else { return "" }
            return String(decoding: UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(self.statement, column))), as: UTF8.self)
        }
        func blob(_ column: Int32) -> Data {
            sqlite3_column_blob(self.statement, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(self.statement, column))) } ?? Data()
        }
    }

    private var handle: OpaquePointer?

    /// The file must exist, so that its access rights are set before the first word is in it.
    init(url: URL) throws {
        let code = sqlite3_open_v2(url.path, &self.handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        guard code == SQLITE_OK else {
            defer { sqlite3_close_v2(self.handle) }
            throw self.error(code)
        }
        sqlite3_extended_result_codes(self.handle, 1)
        sqlite3_busy_timeout(self.handle, 2000) // the command line tool may have the file open too
    }

    deinit { sqlite3_close_v2(self.handle) }

    func run(_ sql: String, _ values: [Value] = []) throws { _ = try self.rows(sql, values) { _ in } }

    /// Several statements without values.
    func script(_ sql: String) throws {
        let code = sqlite3_exec(self.handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw self.error(code) }
    }

    func rows<Result>(_ sql: String, _ values: [Value] = [], _ read: (Row) throws -> Result) throws -> [Result] {
        var prepared: OpaquePointer?
        let code = sqlite3_prepare_v2(self.handle, sql, -1, &prepared, nil)
        guard code == SQLITE_OK, let statement = prepared else { throw self.error(code) }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() { self.bind(value, at: Int32(index + 1), of: statement) }
        var results: [Result] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: results.append(try read(Row(statement: statement)))
            case SQLITE_DONE: return results
            case let code: throw self.error(code)
            }
        }
    }

    func transaction(_ work: () throws -> Void) throws {
        try self.run("BEGIN IMMEDIATE")
        do {
            try work()
            try self.run("COMMIT")
        } catch {
            try? self.run("ROLLBACK")
            throw error
        }
    }

    private func bind(_ value: Value, at index: Int32, of statement: OpaquePointer) {
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self) // SQLITE_TRANSIENT
        switch value {
        case let .int(value): sqlite3_bind_int64(statement, index, value)
        case let .real(value): sqlite3_bind_double(statement, index, value)
        case let .text(value): sqlite3_bind_text(statement, index, value, Int32(value.utf8.count), copy)
        case let .blob(value): _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), copy) }
        case .null: sqlite3_bind_null(statement, index)
        }
    }

    private func error(_ code: Int32) -> DatabaseError {
        DatabaseError(code: code, message: self.handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no memory")
    }
}
