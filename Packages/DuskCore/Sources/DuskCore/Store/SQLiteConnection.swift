// Minimal wrapper over the SQLite C API: one connection, prepared statements, typed
// binding and reading, nested-free transactions. Not thread-safe on its own; `SQLiteStore`
// serializes access.
import Foundation
import SQLite3

/// A failure reported by SQLite (or a NULL where a value was required).
public struct SQLiteError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: Int32
    public let message: String

    public init(code: Int32, message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "sqlite \(code): \(message)" }
}

/// A value bound to a statement parameter.
enum SQLiteValue {
    case int(Int64)
    case text(String)
    case null

    static func optional(_ value: Int64?) -> SQLiteValue { value.map { .int($0) } ?? .null }
    static func bool(_ value: Bool) -> SQLiteValue { .int(value ? 1 : 0) }
}

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// One row of a result, valid only inside the row callback.
struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }

    func int64(_ column: Int32) throws -> Int64 {
        guard !isNull(column) else { throw SQLiteError(code: SQLITE_MISMATCH, message: "NULL in column \(column)") }
        return sqlite3_column_int64(statement, column)
    }

    func optionalInt64(_ column: Int32) -> Int64? {
        isNull(column) ? nil : sqlite3_column_int64(statement, column)
    }

    func bool(_ column: Int32) throws -> Bool { try int64(column) != 0 }

    func string(_ column: Int32) throws -> String {
        guard let value = optionalString(column) else {
            throw SQLiteError(code: SQLITE_MISMATCH, message: "NULL in column \(column)")
        }
        return value
    }

    func optionalString(_ column: Int32) -> String? {
        guard !isNull(column), let bytes = sqlite3_column_text(statement, column) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, column))
        return String(decoding: UnsafeRawBufferPointer(start: bytes, count: count), as: UTF8.self)
    }
}

final class SQLiteConnection {
    private let db: OpaquePointer

    init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &handle, flags, nil)
        guard status == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(path)"
            if let handle { sqlite3_close(handle) }
            throw SQLiteError(code: status, message: message)
        }
        db = handle
    }

    deinit { sqlite3_close(db) }

    private func failure(_ code: Int32) -> SQLiteError {
        SQLiteError(code: code, message: String(cString: sqlite3_errmsg(db)))
    }

    /// Run one or more statements without parameters (`Connection::execute_batch`).
    func batch(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(db, sql, nil, nil, &error)
        if status != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(error)
            throw SQLiteError(code: status, message: message)
        }
    }

    private func prepare(_ sql: String, _ params: [SQLiteValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else { throw failure(status) }
        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            let bound: Int32
            switch value {
            case .int(let number): bound = sqlite3_bind_int64(statement, index, number)
            case .text(let text): bound = sqlite3_bind_text(statement, index, text, Int32(text.utf8.count), transient)
            case .null: bound = sqlite3_bind_null(statement, index)
            }
            if bound != SQLITE_OK {
                sqlite3_finalize(statement)
                throw failure(bound)
            }
        }
        return statement
    }

    /// Run one statement, return the number of changed rows (`Connection::execute`).
    @discardableResult
    func execute(_ sql: String, _ params: [SQLiteValue] = []) throws -> Int {
        let statement = try prepare(sql, params)
        defer { sqlite3_finalize(statement) }
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW { status = sqlite3_step(statement) }
        guard status == SQLITE_DONE else { throw failure(status) }
        return Int(sqlite3_changes(db))
    }

    /// Run a query and map every row.
    func query<T>(_ sql: String, _ params: [SQLiteValue] = [], _ map: (SQLiteRow) throws -> T) throws -> [T] {
        let statement = try prepare(sql, params)
        defer { sqlite3_finalize(statement) }
        var rows: [T] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return rows }
            guard status == SQLITE_ROW else { throw failure(status) }
            rows.append(try map(SQLiteRow(statement: statement)))
        }
    }

    /// The first row of a query (`Connection::query_row`); an error when there is none.
    func row<T>(_ sql: String, _ params: [SQLiteValue] = [], _ map: (SQLiteRow) throws -> T) throws -> T {
        let statement = try prepare(sql, params)
        defer { sqlite3_finalize(statement) }
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { throw SQLiteError(code: SQLITE_NOTFOUND, message: "query returned no rows") }
        guard status == SQLITE_ROW else { throw failure(status) }
        return try map(SQLiteRow(statement: statement))
    }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(db) }

    var userVersion: Int64 {
        get throws { try row("PRAGMA user_version") { try $0.int64(0) } }
    }

    /// Whether `table` has `column`. Both are names from the code, never input.
    func hasColumn(_ table: String, _ column: String) throws -> Bool {
        try query("SELECT 1 FROM pragma_table_info(?) WHERE name=?", [.text(table), .text(column)]) { _ in true }
            .isEmpty == false
    }

    /// BEGIN DEFERRED … COMMIT; any thrown error rolls back (a dropped rusqlite `Transaction`).
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try batch("BEGIN")
        do {
            let result = try body()
            try batch("COMMIT")
            return result
        } catch {
            try? batch("ROLLBACK")
            throw error
        }
    }
}
