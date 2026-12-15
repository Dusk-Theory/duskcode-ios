// The SQL of native/src/databases/schema.sql and v3.sql, verbatim, so the file format is
// the one Android uses.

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
