// Chats, projects and settings in SQLite (`import SQLite3`). The file format is the one
// Android uses plus the iOS-only versions 5 to 7 and the `seals` table; see Schema.swift.
import Foundation

/// SQLite-backed `ChatStore`. `path` is a file path or ":memory:".
///
/// One connection; every call holds a lock for its whole duration, so the store is safe to
/// use from any thread even though the engine calls it from one actor only.
///
/// Sealed records: the settings, every chat's stored policy, every project and every
/// scheduled task carry a MAC (`Sealer`), because commands of the built-in shell can write
/// this file. Each read checks it; a record that fails is replaced by its safe state at once
/// and reported through `takeTampering()`: settings become `Settings.default` (no
/// endpoint), a policy becomes `Policy.default`, a project or a schedule is removed. Messages, actions, titles and the chat–project
/// links are not sealed: a command can still edit the history, until the shell gets a
/// file-access policy that keeps it out of Application Support.
public final class SQLiteStore: ChatStore, @unchecked Sendable {
    let db: SQLiteConnection
    private let lock = NSLock()
    let sealer: Sealer
    /// Records found changed since the last `takeTampering()`.
    var tampering: Tampering = []

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }()

    /// Open (create, migrate) the database. With `sealer.adopting` every record is sealed
    /// as found: the one-time step for a database from before sealing (see `Sealer`).
    public init(path: String, sealer: Sealer) throws {
        self.sealer = sealer
        db = try SQLiteConnection(path: path)
        try db.defineSearchFunctions()
        try db.batch(Schema.base)
        try db.transaction {
            if try db.userVersion < 1 { try db.batch(Schema.v1) }
            if try db.userVersion < 2 { try db.batch(Schema.v2) }
            if try db.userVersion < 3 { try db.batch(Schema.v3) }
            if try db.userVersion < 4 { try db.batch(Schema.v4) }
            if try db.userVersion < 5 {
                for added in Schema.v5Columns where try !db.hasColumn(added.table, added.column) {
                    try db.batch("ALTER TABLE \(added.table) ADD COLUMN \(added.column) \(added.type)")
                }
                try db.batch(Schema.v5)
            }
            if try db.userVersion < 6 { try db.batch(Schema.v6) }
            try db.batch(Schema.seals)
            let defaults = try Self.json(Settings.default)
            let inserted = try db.execute("INSERT OR IGNORE INTO preferences VALUES(1, 1, ?)", [.text(defaults)])
            if inserted > 0 {
                try db.execute("INSERT INTO chats(title,folder) VALUES ('','')")
                try sealLocked(Self.settingsRecord, [defaults])
            }
            if sealer.adopting { try adoptLocked() }
            // After adopting: a record is checked against its seal before it moves.
            if try db.userVersion < 7 {
                try moveToBuiltInShellLocked()
                try db.batch(Schema.v7)
            }
        }
    }

    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    static func json(_ value: some Encodable) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // MARK: Seals

    private static let settingsRecord = "settings"

    private static func policyRecord(_ chat: Int64) -> String { "policy:\(chat)" }

    private static func projectRecord(_ id: Int64) -> String { "project:\(id)" }

    /// The sealed fields of a project, as stored. `legacyShell` is its `termux` column: true
    /// only for an a-Shell project kept as it was by schema v7 (`moveToBuiltInShellLocked`).
    private static func fields(_ project: Project, legacyShell: Bool = false) -> [String] {
        [project.name, project.path, legacyShell ? "1" : "0", project.note]
    }

    func sealLocked(_ record: String, _ fields: [String]) throws {
        try db.execute("INSERT OR REPLACE INTO seals(record,mac) VALUES(?,?)",
                       [.text(record), .text(sealer.seal(record, fields))])
    }

    func unsealLocked(_ record: String) throws {
        try db.execute("DELETE FROM seals WHERE record=?", [.text(record)])
    }

    /// Seal every record as it is stored now.
    private func adoptLocked() throws {
        try sealLocked(Self.settingsRecord, [db.row("SELECT settings FROM preferences") { try $0.string(0) }])
        let policies = try db.query("SELECT id,policy FROM chats WHERE policy IS NOT NULL") {
            (try $0.int64(0), try $0.string(1))
        }
        for (chat, json) in policies { try sealLocked(Self.policyRecord(chat), [json]) }
        for row in try db.query("SELECT id,name,path,termux,note FROM projects", [], Self.projectRow) {
            try sealLocked(Self.projectRecord(row.project.id), Self.fields(row.project, legacyShell: row.legacyShell))
        }
        try adoptSchedulesLocked()
    }

    public func takeTampering() -> Tampering {
        locked {
            defer { tampering = [] }
            return tampering
        }
    }

    // MARK: Preferences

    public func settings() throws -> Settings {
        try locked {
            let (json, mac) = try db.row("""
                SELECT settings,(SELECT mac FROM seals WHERE record=?) FROM preferences
                """, [.text(Self.settingsRecord)]) { (try $0.string(0), $0.optionalString(1)) }
            if sealer.verify(mac, Self.settingsRecord, [json]) {
                let stored = try Self.decode(Settings.self, json)
                guard stored.revision < Settings.currentRevision else { return stored }
                // A one-time step, stored and sealed like any other change.
                let migrated = stored.migrated()
                try configureLocked(migrated)
                return migrated
            }
            try configureLocked(.default)
            tampering.insert(.settings)
            return .default
        }
    }

    public func configure(_ settings: Settings) throws {
        try locked { try configureLocked(settings) }
    }

    private func configureLocked(_ settings: Settings) throws {
        let json = try Self.json(settings)
        try db.transaction {
            try db.execute("UPDATE preferences SET settings = ?", [.text(json)])
            try sealLocked(Self.settingsRecord, [json])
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
            // Times (since v5) are far above message ids, so a chat used since then comes
            // before every chat only used before.
            try db.query("""
                SELECT id,title,project,pinned,updated,folder FROM chats ORDER BY pinned DESC, \
                COALESCE(updated,(SELECT MAX(id) FROM messages WHERE chat=chats.id),9223372036854775807) DESC, id DESC
                """) { row in
                let folder = row.optionalString(5)
                return Chat(id: try row.int64(0), title: try row.string(1), project: row.optionalInt64(2),
                            pinned: try row.bool(3), updated: row.optionalInt64(4),
                            folder: folder?.isEmpty == false ? folder : nil)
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
    public func newChat(project: Int64?, created: Int64?) throws -> Int64 {
        try locked {
            try db.transaction {
                let inserted = try db.execute("""
                    INSERT INTO chats(title,project,folder,updated) SELECT '',?1,'',?2
                    WHERE ?1 IS NULL OR EXISTS(SELECT 1 FROM projects WHERE id=?1)
                    """, [.optional(project), .optional(created)])
                guard inserted == 1 else { throw DuskError.stale }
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

    public func pinChat(_ id: Int64, pinned: Bool) throws {
        try locked {
            let changed = try db.execute("UPDATE chats SET pinned=? WHERE id=?", [.bool(pinned), .int(id)])
            guard changed == 1 else { throw DuskError.missingChat }
        }
    }

    public func folder(chat: Int64) throws -> SessionFolder {
        let stored = try locked {
            try db.row("SELECT folder FROM chats WHERE id=?", [.int(chat)]) { $0.optionalString(0) }
        }
        guard let stored else { return .none }
        if stored.isEmpty { return .pending }
        return ChatFolders.isFolder(stored) ? .ready(stored) : .none
    }

    public func setFolder(chat: Int64, folder: String) throws {
        try locked {
            _ = try db.execute("UPDATE chats SET folder=? WHERE id=?", [.text(folder), .int(chat)])
        }
    }

    public func delete(_ id: Int64) throws {
        try locked {
            try db.transaction {
                try db.execute("DELETE FROM chats WHERE id=?", [.int(id)])
                try unsealLocked(Self.policyRecord(id))
                try db.execute("INSERT INTO chats(title,folder) SELECT '','' WHERE NOT EXISTS(SELECT 1 FROM chats)")
                try db.execute("UPDATE preferences SET active=(SELECT MAX(id) FROM chats) WHERE active=?", [.int(id)])
            }
        }
    }

    // MARK: Messages

    public func history(_ chat: Int64) throws -> [Message] {
        try locked {
            var history = try db.query(
                "SELECT role, content, detail, elapsed, id, pinned, created FROM messages WHERE chat=? ORDER BY id",
                [.int(chat)]
            ) { row in
                Message(role: try row.string(0), content: try row.string(1), detail: try row.string(2),
                        elapsed: row.optionalInt64(3), id: try row.int64(4), pinned: try row.bool(5),
                        created: row.optionalInt64(6))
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
            let attachments = try db.query("""
                SELECT message,payload FROM attachments JOIN messages ON messages.id=attachments.message \
                WHERE messages.chat=? ORDER BY attachments.rowid
                """, [.int(chat)]) { row in (try row.int64(0), try row.string(1)) }
            for (message, payload) in attachments {
                // Not sealed: a row edited from outside is dropped unless it is still a
                // valid payload, which names nothing outside a chat's sources/ folder.
                if let position = index[message], let attachment = try? Self.decode(Attachment.self, payload),
                   attachment.isValid {
                    history[position].attachments.append(attachment)
                }
            }
            return history
        }
    }

    public func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?,
                       created: Int64?) throws {
        try locked {
            try db.transaction {
                if role == "user" {
                    try db.execute("UPDATE chats SET title=? WHERE id=? AND title=''",
                                   [.text(Self.title(from: content)), .int(chat)])
                }
                try db.execute("INSERT INTO messages(chat,role,content,detail,elapsed,created) VALUES (?,?,?,?,?,?)",
                               [.int(chat), .text(role), .text(content), .text(detail), .optional(elapsed),
                                .optional(created)])
                if let created { try db.execute("UPDATE chats SET updated=? WHERE id=?", [.int(created), .int(chat)]) }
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
    public func fork(chat: Int64, through: Int64, title: String, created: Int64?) throws -> Int64 {
        try locked {
            try db.transaction {
                // A fork gets a session folder of its own at its first send.
                let inserted = try db.execute("""
                    INSERT INTO chats(title,folder,updated) SELECT ?,'',? \
                    WHERE EXISTS(SELECT 1 FROM messages WHERE chat=? AND id=?)
                    """, [.text(title), .optional(created), .int(chat), .int(through)])
                guard inserted == 1 else { throw DuskError.stale }
                let fork = db.lastInsertRowID
                // The policy is copied as verified, never as found: a forged one is not passed on.
                let policy = try storedPolicyLocked(chat: chat)
                try db.execute("UPDATE chats SET project=(SELECT project FROM chats WHERE id=?),policy=? WHERE id=?",
                               [.int(chat), policy.map { .text($0) } ?? .null, .int(fork)])
                if let policy { try sealLocked(Self.policyRecord(fork), [policy]) }
                try db.execute("""
                    INSERT INTO messages(chat,role,content,detail,elapsed,pinned,created)
                    SELECT ?,role,content,detail,elapsed,pinned,created FROM messages WHERE chat=? AND id<=? ORDER BY id
                    """, [.int(fork), .int(chat), .int(through)])
                try db.execute("""
                    WITH original AS (SELECT id,row_number() OVER(ORDER BY id) AS n FROM messages WHERE chat=? AND id<=?),
                    copied AS (SELECT id,row_number() OVER(ORDER BY id) AS n FROM messages WHERE chat=?)
                    INSERT INTO actions(message,payload) SELECT copied.id,a.payload FROM original JOIN copied USING(n)
                    JOIN actions a ON a.message=original.id ORDER BY a.id
                    """, [.int(chat), .int(through), .int(fork)])
                // The copies keep pointing at the files in the original chat's folder.
                try db.execute("""
                    WITH original AS (SELECT id,row_number() OVER(ORDER BY id) AS n FROM messages WHERE chat=? AND id<=?),
                    copied AS (SELECT id,row_number() OVER(ORDER BY id) AS n FROM messages WHERE chat=?)
                    INSERT INTO attachments(id,message,payload) SELECT lower(hex(randomblob(16))),copied.id,a.payload
                    FROM original JOIN copied USING(n) JOIN attachments a ON a.message=original.id ORDER BY a.rowid
                    """, [.int(chat), .int(through), .int(fork)])
                try copyTasksLocked(from: chat, to: fork)
                try db.execute("UPDATE preferences SET active=?", [.int(fork)])
                return fork
            }
        }
    }

    public func addAttachments(message: Int64, _ attachments: [Attachment]) throws {
        try locked {
            try db.transaction {
                for attachment in attachments {
                    // The row id is the message and the attachment id, so a fork's copy of the
                    // same attachment gets a row of its own.
                    try db.execute("INSERT INTO attachments(id,message,payload) VALUES(?,?,?)",
                                   [.text("\(message):\(attachment.id)"), .int(message), .text(Self.json(attachment))])
                }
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

    /// Projects whose seal verifies; any other project is removed here.
    public func projects() throws -> [Project] {
        try locked {
            let rows = try db.query("""
                SELECT id,name,path,termux,note,mac FROM projects LEFT JOIN seals ON record='project:'||id \
                ORDER BY name COLLATE NOCASE
                """) { row in (try Self.projectRow(row), row.optionalString(5)) }
            var verified: [Project] = []
            for (row, mac) in rows {
                let project = row.project
                let record = Self.projectRecord(project.id)
                if sealer.verify(mac, record, Self.fields(project, legacyShell: row.legacyShell)) {
                    verified.append(project)
                } else {
                    try db.transaction {
                        try unsealSchedulesLocked(project: project.id)
                        try db.execute("DELETE FROM projects WHERE id=?", [.int(project.id)])
                        try unsealLocked(record)
                    }
                    tampering.insert(.project)
                }
            }
            return verified
        }
    }

    /// A project and its `termux` column from `id,name,path,termux,note`.
    private static func projectRow(_ row: SQLiteRow) throws -> (project: Project, legacyShell: Bool) {
        (Project(id: try row.int64(0), name: try row.string(1), path: try row.string(2), note: try row.string(4)),
         try row.bool(3))
    }

    /// Schema v7: the built-in shell is the only shell. A project saved for a-Shell
    /// (`termux` 1) becomes a built-in one when its seal holds and no built-in project has
    /// its folder. Otherwise it stays as stored: a twin of a built-in project keeps its
    /// chats and tasks and opens in the built-in shell too (its seal still names the old
    /// column), and one whose seal fails is left for `projects()` to remove as before, so
    /// the move never vouches for a forged row. May run again.
    private func moveToBuiltInShellLocked() throws {
        let rows = try db.query("""
            SELECT id,name,path,termux,note,(SELECT mac FROM seals WHERE record='project:'||id) FROM projects
            WHERE termux<>0 AND NOT EXISTS(SELECT 1 FROM projects AS twin WHERE twin.termux=0 AND twin.path=projects.path)
            """) { row in (try Self.projectRow(row), row.optionalString(5)) }
        for (row, mac) in rows {
            let record = Self.projectRecord(row.project.id)
            guard sealer.verify(mac, record, Self.fields(row.project, legacyShell: row.legacyShell)) else { continue }
            try db.execute("UPDATE projects SET termux=0 WHERE id=?", [.int(row.project.id)])
            try sealLocked(record, Self.fields(row.project))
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
    /// every use (`validPath`). Paths in `chats/` are reserved for the chats' folders.
    static func validProject(_ project: Project) -> Bool {
        let path = project.path
        return !project.name.isBlank
            && project.name.utf8.count <= 320
            && project.note.count <= Limits.noteCharacters
            && path.utf8.count <= 512
            && !path.unicodeScalars.contains { [Unicode.GeneralCategory.control, .format].contains($0.properties.generalCategory) }
            && path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy { !$0.isEmpty && !$0.elementsEqual(".".unicodeScalars) && !$0.elementsEqual("..".unicodeScalars) }
            && !ChatFolders.reserves(path)
    }

    /// Insert and seal a new project, already validated; return its id.
    private func insertProjectLocked(_ project: Project) throws -> Int64 {
        var stored = project
        stored.name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let inserted = try db.execute(
            "INSERT OR IGNORE INTO projects(name,path,termux,note) VALUES(?,?,0,?)",
            [.text(stored.name), .text(project.path), .text(project.note)])
        guard inserted == 1 else { throw DuskError.duplicateProject }
        stored.id = db.lastInsertRowID
        try sealLocked(Self.projectRecord(stored.id), Self.fields(stored))
        return stored.id
    }

    @discardableResult
    public func createProject(_ project: Project, created: Int64?) throws -> Int64 {
        guard project.id == 0, Self.validProject(project) else { throw DuskError.invalidProject }
        return try locked {
            try db.transaction {
                let id = try insertProjectLocked(project)
                try db.execute("INSERT INTO chats(title,project,folder,updated) VALUES ('',?,'',?)",
                               [.int(id), .optional(created)])
                let chat = db.lastInsertRowID
                try db.execute("UPDATE preferences SET active=?", [.int(chat)])
                return chat
            }
        }
    }

    public func saveProject(chat: Int64, project: Project) throws {
        guard Self.validProject(project) else { throw DuskError.invalidProject }
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try locked {
            try db.transaction {
                if project.id == 0 {
                    let id = try insertProjectLocked(project)
                    try db.execute("UPDATE chats SET project=? WHERE id=?", [.int(id), .int(chat)])
                    return
                }
                var stored = project
                stored.name = name
                // The column is resealed as stored, so it must be the sealed one.
                guard let legacyShell = try sealedShellLocked(project) else { throw DuskError.stale }
                try db.execute("UPDATE projects SET name=?,note=? WHERE id=?",
                               [.text(name), .text(project.note), .int(project.id)])
                try sealLocked(Self.projectRecord(stored.id), Self.fields(stored, legacyShell: legacyShell))
            }
        }
    }

    /// The `termux` column of the stored row of `project` (same id and path) when its seal
    /// holds; nil when there is no such row or it was changed outside the store.
    private func sealedShellLocked(_ project: Project) throws -> Bool? {
        let rows = try db.query("""
            SELECT id,name,path,termux,note,(SELECT mac FROM seals WHERE record='project:'||id) FROM projects
            WHERE id=? AND path=?
            """, [.int(project.id), .text(project.path)]) { row in (try Self.projectRow(row), row.optionalString(5)) }
        guard let (row, mac) = rows.first,
              sealer.verify(mac, Self.projectRecord(row.project.id), Self.fields(row.project, legacyShell: row.legacyShell))
        else { return nil }
        return row.legacyShell
    }

    public func forgetProject(_ id: Int64) throws {
        try locked {
            try db.transaction {
                try unsealSchedulesLocked(project: id)
                try db.execute("DELETE FROM projects WHERE id=?", [.int(id)])
                try unsealLocked(Self.projectRecord(id))
            }
        }
    }

    /// The stored policy, `Policy.default` when none was stored or the stored one is not sealed.
    public func policy(chat: Int64) throws -> Policy {
        try locked {
            try storedPolicyLocked(chat: chat).map { try Self.decode(Policy.self, $0) } ?? .default
        }
    }

    /// The policy JSON of a chat if its seal verifies; nil when none is stored. A policy
    /// that fails is removed, which leaves the default.
    private func storedPolicyLocked(chat: Int64) throws -> String? {
        let record = Self.policyRecord(chat)
        let (json, mac) = try db.row("SELECT policy,(SELECT mac FROM seals WHERE record=?) FROM chats WHERE id=?",
                                     [.text(record), .int(chat)]) { ($0.optionalString(0), $0.optionalString(1)) }
        guard let json else { return nil }
        if sealer.verify(mac, record, [json]) { return json }
        try db.execute("UPDATE chats SET policy=NULL WHERE id=?", [.int(chat)])
        try unsealLocked(record)
        tampering.insert(.policy)
        return nil
    }

    public func setPolicy(chat: Int64, policy: Policy) throws {
        guard policy.isValid else { throw DuskError.invalidLimits }
        let json = try Self.json(policy)
        try locked {
            try db.transaction {
                let changed = try db.execute("UPDATE chats SET policy=? WHERE id=?", [.text(json), .int(chat)])
                if changed == 1 { try sealLocked(Self.policyRecord(chat), [json]) }
            }
        }
    }

    // MARK: Search

    public func search(_ query: String, limit: Int) throws -> [SearchHit] {
        try locked {
            try db.query("""
                SELECT m.chat, c.title, m.id, m.role, m.content, m.created FROM messages m JOIN chats c ON c.id = m.chat
                WHERE m.role IN ('user','assistant') AND dusk_contains(m.content, ?) ORDER BY m.id DESC LIMIT ?
                """, [.text(query), .int(Int64(limit))]) { row in
                SearchHit(chat: try row.int64(0), title: try row.string(1), message: try row.int64(2), role: try row.string(3),
                          snippet: TextFold.snippet(try row.string(4), query: query), created: row.optionalInt64(5))
            }
        }
    }
}
