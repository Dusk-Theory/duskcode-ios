// The SQL of native/src/databases/schema.sql and v3.sql, verbatim, so versions 1...4 are
// the file format Android uses. Versions 5 to 7 and the `seals` table are iOS-only (decision D2):
// a database stays on its device and Android never opens an iOS one, so the formats may
// part. Android's migrator only checks `user_version < n`, so it would leave v5 alone, but it
// would not keep `created`, `updated`, `pinned` or `folder` up to date.

enum Schema {
    /// schema.sql: run on every open (all statements are idempotent).
    static let base = """
        PRAGMA foreign_keys = ON;
        CREATE TABLE IF NOT EXISTS chats (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS messages (
            id INTEGER PRIMARY KEY,
            chat INTEGER NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            detail TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS history ON messages(chat,id);
        CREATE TABLE IF NOT EXISTS preferences (
            id INTEGER PRIMARY KEY CHECK (id=1),
            active INTEGER NOT NULL,
            settings TEXT NOT NULL
        );
        """

    /// v0.1 did not record durations. Historical values stay unknown.
    static let v1 = "ALTER TABLE messages ADD COLUMN elapsed INTEGER; PRAGMA user_version = 1;"

    static let v2 = "ALTER TABLE messages ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0; PRAGMA user_version = 2;"

    /// v3.sql: projects, per-chat project and policy, recorded actions.
    static let v3 = """
        CREATE TABLE projects (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL, path TEXT NOT NULL, termux INTEGER NOT NULL, note TEXT NOT NULL,
            UNIQUE(termux,path)
        );
        ALTER TABLE chats ADD COLUMN project INTEGER REFERENCES projects(id) ON DELETE SET NULL;
        ALTER TABLE chats ADD COLUMN policy TEXT;
        CREATE TABLE actions (
            id INTEGER PRIMARY KEY,
            message INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
            payload TEXT NOT NULL
        );
        CREATE INDEX action_order ON actions(message,id);
        PRAGMA user_version=3;
        """

    /// Legacy preferences did not distinguish default step budgets from explicit choices.
    static let v4 = """
        UPDATE preferences SET settings = json_set(settings, '$.steps', 0)
        WHERE json_extract(settings, '$.steps') IN (4, 100);
        PRAGMA user_version = 4;
        """

    /// iOS-only, additive. `messages.created` and `chats.updated` are Unix milliseconds the
    /// engine stamps; rows from before stay NULL (as `elapsed` did in v1). `chats.folder` is
    /// the chat's session folder: NULL for a chat that already had messages here (it keeps
    /// working in the workspace root), '' until the first send creates it, then its path
    /// relative to the workspace (`SessionFolder`). `tasks` holds the agent's task board and
    /// `attachments` the files sent with a message, both as JSON payloads like `actions`.
    ///
    /// The columns are added one by one where missing (`v5Columns`), then `v5` runs; every
    /// step may run again on a file whose version was set back.
    static let v5Columns = [
        (table: "messages", column: "created", type: "INTEGER"),
        (table: "chats", column: "folder", type: "TEXT"),
        (table: "chats", column: "pinned", type: "INTEGER NOT NULL DEFAULT 0"),
        (table: "chats", column: "updated", type: "INTEGER"),
    ]

    static let v5 = """
        UPDATE chats SET folder='' WHERE folder IS NULL AND NOT EXISTS(SELECT 1 FROM messages WHERE chat=chats.id);
        CREATE TABLE IF NOT EXISTS tasks (
            id TEXT PRIMARY KEY,
            chat INTEGER NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            payload TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS task_order ON tasks(chat,position);
        CREATE TABLE IF NOT EXISTS attachments (
            id TEXT PRIMARY KEY,
            message INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
            payload TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS attachment_order ON attachments(message);
        PRAGMA user_version = 5;
        """

    /// iOS-only, additive: scheduled tasks (`Schedule`). `project` is required (D23) and a
    /// task goes with its project; `chat` (the chat every run continues, NULL for a new chat
    /// each time) and `last_chat` are let go with their chat. `payload` holds title, prompt
    /// and repeat as JSON; `next` and `last` are Unix milliseconds. Project, payload and
    /// `enabled` are sealed (`schedule:<id>`); the chat columns are not, since deleting a
    /// chat changes them, and every run checks the chat again. May run again.
    static let v6 = """
        CREATE TABLE IF NOT EXISTS schedules (
            id TEXT PRIMARY KEY,
            project INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
            chat INTEGER REFERENCES chats(id) ON DELETE SET NULL,
            payload TEXT NOT NULL,
            enabled INTEGER NOT NULL,
            next INTEGER,
            last INTEGER,
            last_chat INTEGER REFERENCES chats(id) ON DELETE SET NULL,
            created INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS schedule_due ON schedules(enabled,next);
        PRAGMA user_version = 6;
        """

    /// iOS-only: the built-in shell is the only shell. `projects.termux` stays, as Android's
    /// format has it, and every project created from now on stores 0; before this runs
    /// `SQLiteStore` moves the sealed a-Shell projects (`termux` 1) it can to 0. No table
    /// changes. May run again.
    static let v7 = "PRAGMA user_version = 7;"

    /// Not in Android's format: the MAC of every sealed record (see `Sealer`), run on every
    /// open. A table of its own leaves Android's tables as they are; a record whose row is
    /// deleted loses its seal with it (`SQLiteStore.delete`, `forgetProject`).
    static let seals = """
        CREATE TABLE IF NOT EXISTS seals (
            record TEXT PRIMARY KEY,
            mac TEXT NOT NULL
        ) WITHOUT ROWID;
        """
}
