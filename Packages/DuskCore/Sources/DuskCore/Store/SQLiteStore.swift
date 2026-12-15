// Chats, projects and settings in SQLite (`import SQLite3`). The file format is the one
// Android uses; see Schema.swift.
import Foundation

/// SQLite-backed `ChatStore`. `path` is a file path or ":memory:".
///
/// One connection; every call holds a lock for its whole duration, so the store is safe to
/// use from any thread even though the engine calls it from one actor only.
public final class SQLiteStore: ChatStore, @unchecked Sendable {
    let db: SQLiteConnection
    private let lock = NSLock()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }()

    public init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try db.batch(Schema.base)
        try db.transaction {
            if try db.userVersion < 1 { try db.batch(Schema.v1) }
            if try db.userVersion < 2 { try db.batch(Schema.v2) }
            if try db.userVersion < 3 { try db.batch(Schema.v3) }
            if try db.userVersion < 4 { try db.batch(Schema.v4) }
            let inserted = try db.execute("INSERT OR IGNORE INTO preferences VALUES(1, 1, ?)",
                                          [.text(Self.json(Settings.default))])
            if inserted > 0 {
                try db.execute("INSERT INTO chats(title) VALUES ('')")
            }
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private static func json(_ value: some Encodable) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // MARK: Preferences

    public func settings() throws -> Settings {
        try locked {
            let json = try db.row("SELECT settings FROM preferences") { try $0.string(0) }
            return try Self.decode(Settings.self, json)
        }
    }

    public func configure(_ settings: Settings) throws {
        try locked {
            _ = try db.execute("UPDATE preferences SET settings = ?", [.text(Self.json(settings))])
        }
    }

    public func active() throws -> Int64 {
        try locked { try activeLocked() }
    }

    private func activeLocked() throws -> Int64 {
        try db.row("SELECT active FROM preferences") { try $0.int64(0) }
    }

    // MARK: Chats

    public func list() throws -> [Chat] {
        try locked {
            try db.query("""
                SELECT id,title,project FROM chats ORDER BY COALESCE((SELECT MAX(id) FROM messages \
                WHERE chat=chats.id),9223372036854775807) DESC, id DESC
                """) { row in
                Chat(id: try row.int64(0), title: try row.string(1), project: row.optionalInt64(2))
            }
        }
    }

    public func select(_ id: Int64) throws {
        try locked {
            let changed = try db.execute(
                "UPDATE preferences SET active=?1 WHERE EXISTS (SELECT 1 FROM chats WHERE id=?1)", [.int(id)])
            guard changed == 1 else { throw DuskError.missingChat }
        }
    }

    @discardableResult
    public func newChat() throws -> Int64 {
        try locked {
            let project = try projectIDLocked(chat: activeLocked())
            return try db.transaction {
                try db.execute("INSERT INTO chats(title,project) VALUES ('',?)", [.optional(project)])
                let id = db.lastInsertRowID
                try db.execute("UPDATE preferences SET active=?", [.int(id)])
                return id
            }
        }
    }

    public func rename(_ id: Int64, title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw DuskError.emptyTitle }
        try locked {
            _ = try db.execute("UPDATE chats SET title=? WHERE id=?", [.text(title), .int(id)])
        }
    }

    public func delete(_ id: Int64) throws {
        try locked {
            try db.transaction {
                try db.execute("DELETE FROM chats WHERE id=?", [.int(id)])
                try db.execute("INSERT INTO chats(title) SELECT '' WHERE NOT EXISTS(SELECT 1 FROM chats)")
                try db.execute("UPDATE preferences SET active=(SELECT MAX(id) FROM chats) WHERE active=?", [.int(id)])
            }
        }
    }

    // MARK: Messages

    public func history(_ chat: Int64) throws -> [Message] {
        try locked {
            var history = try db.query(
                "SELECT role, content, detail, elapsed, id, pinned FROM messages WHERE chat=? ORDER BY id",
                [.int(chat)]
            ) { row in
                Message(role: try row.string(0), content: try row.string(1), detail: try row.string(2),
                        elapsed: row.optionalInt64(3), id: try row.int64(4), pinned: try row.bool(5))
            }
            var index: [Int64: Int] = [:]
            for (position, message) in history.enumerated() { index[message.id] = position }
            let actions = try db.query("""
                SELECT message,payload FROM actions JOIN messages ON messages.id=actions.message \
                WHERE messages.chat=? ORDER BY actions.id
                """, [.int(chat)]) { row in (try row.int64(0), try row.string(1)) }
            for (message, payload) in actions {
                if let position = index[message] {
                    history[position].actions.append(try Self.decode(ActivityStep.self, payload))
                }
            }
            return history
        }
    }

    public func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?) throws {
        try locked {
            try db.transaction {
                if role == "user" {
                    try db.execute("UPDATE chats SET title=? WHERE id=? AND title=''",
                                   [.text(Self.title(from: content)), .int(chat)])
                }
                try db.execute("INSERT INTO messages(chat,role,content,detail,elapsed) VALUES (?,?,?,?,?)",
                               [.int(chat), .text(role), .text(content), .text(detail), .optional(elapsed)])
            }
        }
    }

    /// The first 48 Unicode scalars of the first line, as Rust's
    /// `content.lines().next().chars().take(48)` (a line ends at "\n" or "\r\n").
    static func title(from content: String) -> String {
        let scalars = content.unicodeScalars
        var line = scalars.prefix { $0 != "\n" }
        if line.endIndex != scalars.endIndex, line.last == "\r" { line = line.dropLast() }
        return String(String.UnicodeScalarView(line.prefix(48)))
    }

    public func lastMessage(_ chat: Int64) throws -> Int64 {
        try locked {
            try db.row("SELECT MAX(id) FROM messages WHERE chat=?", [.int(chat)]) { try $0.int64(0) }
        }
    }

    public func pin(chat: Int64, message: Int64, pinned: Bool) throws {
        try locked {
            let changed = try db.execute("UPDATE messages SET pinned=? WHERE chat=? AND id=?",
                                         [.bool(pinned), .int(chat), .int(message)])
            guard changed == 1 else { throw DuskError.stale }
        }
    }

    @discardableResult
    public func fork(chat: Int64, through: Int64, title: String) throws -> Int64 {
        try locked {
            try db.transaction {
                let created = try db.execute(
                    "INSERT INTO chats(title) SELECT ? WHERE EXISTS(SELECT 1 FROM messages WHERE chat=? AND id=?)",
                    [.text(title), .int(chat), .int(through)])
                guard created == 1 else { throw DuskError.stale }
                let fork = db.lastInsertRowID
                try db.execute("UPDATE chats SET (project,policy)=(SELECT project,policy FROM chats WHERE id=?) WHERE id=?",
                               [.int(chat), .int(fork)])
                try db.execute("""
                    INSERT INTO messages(chat,role,content,detail,elapsed,pinned)
                    SELECT ?,role,content,detail,elapsed,pinned FROM messages WHERE chat=? AND id<=? ORDER BY id
                    """, [.int(fork), .int(chat), .int(through)])
                try db.execute("""
                    WITH original AS (SELECT id,row_number() OVER(ORDER BY id) AS n FROM messages WHERE chat=? AND id<=?),
                    copied AS (SELECT id,row_number() OVER(ORDER BY id) AS n FROM messages WHERE chat=?)
                    INSERT INTO actions(message,payload) SELECT copied.id,a.payload FROM original JOIN copied USING(n)
                    JOIN actions a ON a.message=original.id ORDER BY a.id
                    """, [.int(chat), .int(through), .int(fork)])
                try db.execute("UPDATE preferences SET active=?", [.int(fork)])
                return fork
            }
        }
    }

    public func record(message: Int64, activity: ActivityStep) throws {
        try locked {
            _ = try db.execute("INSERT INTO actions(message,payload) VALUES(?,?)",
                               [.int(message), .text(Self.json(activity))])
        }
    }

    // MARK: Projects and policy

    public func projects() throws -> [Project] {
        try locked {
            try db.query("SELECT id,name,path,termux,note FROM projects ORDER BY name COLLATE NOCASE") { row in
                Project(id: try row.int64(0), name: try row.string(1), path: try row.string(2),
                        termux: try row.bool(3), note: try row.string(4))
            }
        }
    }

    public func projectID(chat: Int64) throws -> Int64? {
        try locked { try projectIDLocked(chat: chat) }
    }

    private func projectIDLocked(chat: Int64) throws -> Int64? {
        try db.row("SELECT project FROM chats WHERE id=?", [.int(chat)]) { $0.optionalInt64(0) }
    }

    public func attach(chat: Int64, project: Int64?) throws {
        try locked {
            let changed = try db.execute("""
                UPDATE chats SET project=?1 WHERE id=?2 AND (?1 IS NULL OR EXISTS(SELECT 1 FROM projects WHERE id=?1))
                """, [.optional(project), .int(chat)])
            guard changed == 1 else { throw DuskError.stale }
        }
    }

    /// The checks of `save_project`: byte lengths as Rust's `str::len`, no control (Cc) or
    /// format (Cf: bidi overrides, zero-width joiners) characters in the path. The path is
    /// split at every "/" scalar, as the file system and sh see it: split by Characters,
    /// "../\u{301}" would be one component. The note is capped in characters
    /// (`Limits.noteCharacters`), as the app's field is. DuskShell checks the path again on
    /// every use (`validPath`).
    static func validProject(_ project: Project) -> Bool {
        let path = project.path
        return !project.name.isBlank
            && project.name.utf8.count <= 320
            && project.note.count <= Limits.noteCharacters
            && path.utf8.count <= 512
            && !path.unicodeScalars.contains { [Unicode.GeneralCategory.control, .format].contains($0.properties.generalCategory) }
            && path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy { !$0.isEmpty && !$0.elementsEqual(".".unicodeScalars) && !$0.elementsEqual("..".unicodeScalars) }
    }

    public func saveProject(chat: Int64, project: Project) throws {
        guard Self.validProject(project) else { throw DuskError.invalidProject }
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try locked {
            try db.transaction {
                if project.id == 0 {
                    let inserted = try db.execute(
                        "INSERT OR IGNORE INTO projects(name,path,termux,note) VALUES(?,?,?,?)",
                        [.text(name), .text(project.path), .bool(project.termux), .text(project.note)])
                    guard inserted == 1 else { throw DuskError.duplicateProject }
                    try db.execute("UPDATE chats SET project=? WHERE id=?", [.int(db.lastInsertRowID), .int(chat)])
                } else {
                    let changed = try db.execute(
                        "UPDATE projects SET name=?,note=? WHERE id=? AND path=? AND termux=?",
                        [.text(name), .text(project.note), .int(project.id), .text(project.path), .bool(project.termux)])
                    guard changed == 1 else { throw DuskError.stale }
                }
            }
        }
    }

    public func forgetProject(_ id: Int64) throws {
        try locked {
            _ = try db.execute("DELETE FROM projects WHERE id=?", [.int(id)])
        }
    }

    public func policy(chat: Int64) throws -> Policy {
        try locked {
            let json = try db.row("SELECT policy FROM chats WHERE id=?", [.int(chat)]) { $0.optionalString(0) }
            return try json.map { try Self.decode(Policy.self, $0) } ?? .default
        }
    }

    public func setPolicy(chat: Int64, policy: Policy) throws {
        guard (-1...10000).contains(policy.turns),
              policy.threshold == 0 || (50...95).contains(policy.threshold),
              policy.note.count <= Limits.noteCharacters else { throw DuskError.invalidLimits }
        try locked {
            _ = try db.execute("UPDATE chats SET policy=? WHERE id=?", [.text(Self.json(policy)), .int(chat)])
        }
    }
}
