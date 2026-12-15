// SQL functions the store defines on its connection. `dusk_contains(text, query)` is
// `TextFold.contains`: 1 when `text` holds `query` with case and diacritics folded, else 0
// (NULL for either is 0). The query is a bound parameter compared as text, so `%` and `_`
// match themselves and nothing in it is read as SQL or as a LIKE pattern.
//
// DETERMINISTIC lets SQLite reuse results within a statement; DIRECTONLY keeps the function
// out of triggers, views and schema expressions, so a database file changed by something
// else cannot make the app run it there.
import Foundation
import SQLite3

extension SQLiteConnection {
    func defineSearchFunctions() throws {
        let flags = SQLITE_UTF8 | SQLITE_DETERMINISTIC | SQLITE_DIRECTONLY
        let status = sqlite3_create_function_v2(db, "dusk_contains", 2, flags, nil, { context, count, values in
            guard count == 2, let values, let text = sqliteText(values[0]), let query = sqliteText(values[1]) else {
                return sqlite3_result_int(context, 0)
            }
            sqlite3_result_int(context, TextFold.contains(text, query) ? 1 : 0)
        }, nil, nil, nil)
        guard status == SQLITE_OK else { throw SQLiteError(code: status, message: "cannot define dusk_contains") }
    }
}

/// A TEXT argument; nil for NULL.
private func sqliteText(_ value: OpaquePointer?) -> String? {
    guard sqlite3_value_type(value) != SQLITE_NULL, let bytes = sqlite3_value_text(value) else { return nil }
    let count = Int(sqlite3_value_bytes(value))
    return String(decoding: UnsafeRawBufferPointer(start: bytes, count: count), as: UTF8.self)
}
