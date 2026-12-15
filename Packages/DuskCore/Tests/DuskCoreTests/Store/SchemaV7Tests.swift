// Schema v7: the built-in shell is the only shell. Projects saved for a-Shell open as
// built-in ones, keep their chats and schedules, and a forged row is never vouched for.
import Foundation
import Testing
@testable import DuskCore

private func temporaryPath(_ name: String) -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("dusk-\(name)-\(UUID().uuidString).db").path
}

private func remove(_ path: String) {
    for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
}

private func shells(_ store: SQLiteStore) throws -> [String: [Int64]] {
    let rows = try store.db.query("SELECT name,termux FROM projects") { (try $0.string(0), try $0.int64(1)) }
    return Dictionary(grouping: rows, by: \.0).mapValues { $0.map(\.1) }
}

/// A database as version 6 left it, never sealed: an a-Shell project, a built-in one and
/// an a-Shell twin of it on the same folder, each with a chat.
private func writeVersion6(_ path: String) throws {
    let legacy = try SQLiteConnection(path: path)
    try legacy.batch(Schema.base)
    try legacy.batch(Schema.v1 + Schema.v2 + Schema.v3 + Schema.v4)
    for added in Schema.v5Columns {
        try legacy.batch("ALTER TABLE \(added.table) ADD COLUMN \(added.column) \(added.type)")
    }
    try legacy.batch(Schema.v5 + Schema.v6)
    try legacy.batch("""
        INSERT INTO projects(name,path,termux,note) VALUES
        ('Remote','remote',1,'use make'),('Site','site',0,''),('Site twin','site',1,'');
        INSERT INTO chats(title,project) VALUES ('a',1),('b',2),('c',3);
        INSERT INTO preferences VALUES(1,1,'{"termux":true,"prompt":"Be brief."}');
        """)
    #expect(try legacy.userVersion == 6)
}

@Test func aShellProjectsOpenInTheBuiltInShell() throws {
    let path = temporaryPath("v6")
    defer { remove(path) }
    try writeVersion6(path)
    do {
        let store = try SQLiteStore(path: path, sealer: .adoptingFixture)
        #expect(try store.db.userVersion == 7)
        #expect(try store.projects().map(\.name) == ["Remote", "Site", "Site twin"])
        #expect(try shells(store) == ["Remote": [0], "Site": [0], "Site twin": [1]])
        #expect(try (1...3).map { try store.projectID(chat: $0) } == [1, 2, 3])
        // The old default shell is ignored, the rest of the settings stay.
        #expect(try store.settings().prompt == "Be brief.")
        // The moved project holds its folder now.
        #expect(throws: DuskError.duplicateProject) {
            try store.saveProject(chat: 1, project: Project(id: 0, name: "Again", path: "remote", note: ""))
        }
        // The twin can still be renamed, as stored.
        var twin = try #require(try store.projects().first { $0.id == 3 })
        twin.name = "Site (old)"
        try store.saveProject(chat: 3, project: twin)
        #expect(store.takeTampering().isEmpty)
    }
    let reopened = try SQLiteStore(path: path)
    #expect(try reopened.projects().map(\.name) == ["Remote", "Site", "Site (old)"])
    #expect(reopened.takeTampering().isEmpty)
    #expect(try reopened.projects().first { $0.id == 1 }?.note == "use make")
}

@Test func aSealedAShellProjectMovesWithItsSchedule() throws {
    let path = temporaryPath("sealed")
    defer { remove(path) }
    do {
        // What an older version saved: an a-Shell project, sealed, with a schedule.
        let store = try SQLiteStore(path: path)
        try store.saveProject(chat: 1, project: Project(id: 0, name: "Remote", path: "remote", note: ""))
        let id = try #require(try store.projects().first?.id)
        try store.db.execute("UPDATE projects SET termux=1 WHERE id=?", [.int(id)])
        try store.sealLocked("project:\(id)", ["Remote", "remote", "1", ""])
        try store.saveSchedule(Schedule(id: "s", project: id, chat: 1, title: "Nightly", prompt: "build",
                                        repeats: .daily(at: Clock(hour: 2, minute: 0)), next: 10), created: 1)
        try store.db.batch("PRAGMA user_version = 6")
    }
    let store = try SQLiteStore(path: path)
    #expect(try store.db.userVersion == 7)
    #expect(try shells(store) == ["Remote": [0]])
    #expect(try store.projects().map(\.name) == ["Remote"])
    #expect(try store.schedules().map(\.id) == ["s"])
    #expect(store.takeTampering().isEmpty)
}

@Test func aForgedAShellProjectIsNotVouchedFor() throws {
    let path = temporaryPath("forged")
    defer { remove(path) }
    do {
        let store = try SQLiteStore(path: path)
        try store.saveProject(chat: 1, project: Project(id: 0, name: "App", path: "app", note: ""))
        // Written by something other than the store: no seal, or a seal made for 0.
        try store.db.execute("INSERT INTO projects(name,path,termux,note) VALUES('Evil','evil',1,'x')")
        try store.db.execute("UPDATE projects SET termux=1 WHERE name='App'")
        try store.db.batch("PRAGMA user_version = 6")
    }
    let store = try SQLiteStore(path: path)
    #expect(try store.db.userVersion == 7)
    #expect(try shells(store) == ["App": [1], "Evil": [1]], "the move skips rows whose seal fails")
    // Nor does a rename reseal the changed column.
    #expect(throws: DuskError.stale) {
        try store.saveProject(chat: 1, project: Project(id: 1, name: "Renamed", path: "app", note: ""))
    }
    #expect(try store.projects().isEmpty)
    #expect(store.takeTampering() == .project)
}

@Test func theMoveRunsAgainWithoutHarm() throws {
    let path = temporaryPath("again")
    defer { remove(path) }
    try writeVersion6(path)
    _ = try SQLiteStore(path: path, sealer: .adoptingFixture)
    let first = try SQLiteStore(path: path)
    try first.db.batch("PRAGMA user_version = 6")
    let again = try SQLiteStore(path: path)
    #expect(try again.db.userVersion == 7)
    #expect(try shells(again) == ["Remote": [0], "Site": [0], "Site twin": [1]])
    #expect(try again.projects().count == 3 && again.takeTampering().isEmpty)
}

@Test func theOldDefaultShellIsReadAndDropped() throws {
    let old = #"{"prompt":"p","termux":true,"terminalTool":true}"#
    let settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
    #expect(settings.prompt == "p" && settings.terminalTool)
    let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
    #expect(written?["termux"] == nil && written?["terminalTool"] as? Bool == true)
}
