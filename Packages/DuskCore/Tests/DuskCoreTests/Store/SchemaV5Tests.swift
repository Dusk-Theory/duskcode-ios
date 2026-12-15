// Schema v5: times, pins, session folders, tasks and attachments.
import Foundation
import Testing
@testable import DuskCore

private func temporaryPath(_ name: String) -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("dusk-\(name)-\(UUID().uuidString).db").path
}

private func remove(_ path: String) {
    for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
}

private func count(_ store: SQLiteStore, _ table: String) throws -> Int64 {
    try store.db.row("SELECT COUNT(*) FROM \(table)") { try $0.int64(0) }
}

/// A database as version 4 left it: two chats with messages, one empty chat, a project.
private func writeVersion4(_ path: String) throws {
    let legacy = try SQLiteConnection(path: path)
    try legacy.batch(Schema.base)
    try legacy.batch(Schema.v1 + Schema.v2 + Schema.v3 + Schema.v4)
    try legacy.batch("""
        INSERT INTO projects(name,path,termux,note) VALUES ('Demo','demo',0,'');
        INSERT INTO chats(title,project) VALUES ('Old',1),('Older',NULL),('',NULL);
        INSERT INTO preferences VALUES(1,1,'{}');
        INSERT INTO messages(chat,role,content,detail,elapsed,pinned) VALUES
        (2,'user','first','',NULL,0),(1,'user','second','',NULL,1),(1,'assistant','answer','info',45,0);
        INSERT INTO actions(message,payload) VALUES (2,'{"command":"ls","termux":false,"path":"","output":"","stopped":false,"report":{"elapsed":5,"code":null,"changes":null}}');
        """)
}

@Test func version4MigratesWithoutLosingAnything() throws {
    let path = temporaryPath("v4")
    defer { remove(path) }
    try writeVersion4(path)
    let store = try SQLiteStore(path: path, sealer: .adoptingFixture)
    #expect(try store.db.userVersion == 5)
    let history = try store.history(1)
    #expect(history.map(\.content) == ["second", "answer"])
    #expect(history.map(\.created) == [nil, nil])
    #expect(history[0].pinned && history[1].elapsed == 45 && history[1].detail == "info")
    #expect(history[0].actions.map(\.command) == ["ls"])
    #expect(try store.projectID(chat: 1) == 1)
    let chats = try store.list()
    // The empty chat first, then by newest message.
    #expect(chats.map(\.id) == [3, 1, 2])
    #expect(chats.allSatisfy { !$0.pinned && $0.updated == nil && $0.folder == nil })
    // Only the chat without messages gets a session folder at its first send.
    let folders = try store.db.query("SELECT folder FROM chats ORDER BY id") { $0.optionalString(0) }
    #expect(folders == [nil, nil, ""])
}

@Test func newRowsCarryTheirTimeAndOldRowsStayUnknown() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.append(chat: 1, role: "user", content: "old", detail: "", elapsed: nil)
    try store.append(chat: 1, role: "user", content: "new", detail: "", elapsed: nil, created: 1_700_000_000_000)
    #expect(try store.history(1).map(\.created) == [nil, 1_700_000_000_000])
    #expect(try store.list()[0].updated == 1_700_000_000_000)
    let chat = try store.newChat(project: nil, created: 1_700_000_000_500)
    #expect(try store.list().first { $0.id == chat }?.updated == 1_700_000_000_500)
    let fork = try store.fork(chat: 1, through: store.lastMessage(1), title: "F", created: 1_700_000_001_000)
    #expect(try store.history(fork).map(\.created) == [nil, 1_700_000_000_000])
    #expect(try store.list().first?.id == fork)
}

@Test func listPutsPinnedChatsFirstThenTheMostRecentlyUpdated() throws {
    let store = try SQLiteStore(path: ":memory:")
    let a = try store.active()
    try store.append(chat: a, role: "user", content: "a", detail: "", elapsed: nil)
    let b = try store.newChat(project: nil, created: 2_000)
    let c = try store.newChat(project: nil, created: 3_000)
    try store.append(chat: b, role: "user", content: "b", detail: "", elapsed: nil, created: 4_000)
    #expect(try store.list().map(\.id) == [b, c, a])
    try store.db.execute("UPDATE chats SET pinned=1 WHERE id=?", [.int(a)])
    #expect(try store.list().map(\.id) == [a, b, c])
}

@Test func newChatNeedsAnExistingProject() throws {
    let store = try SQLiteStore(path: ":memory:")
    #expect(throws: DuskError.stale) { try store.newChat(project: 42, created: nil) }
    #expect(try store.list().count == 1)
}

@Test func deletingAChatRemovesItsTasksAndAttachments() throws {
    let store = try SQLiteStore(path: ":memory:")
    let chat = try store.newChat(project: nil, created: 1)
    try store.append(chat: chat, role: "user", content: "x", detail: "", elapsed: nil, created: 1)
    let message = try store.lastMessage(chat)
    try store.db.execute("INSERT INTO tasks(id,chat,position,payload) VALUES ('t1',?,0,'{}')", [.int(chat)])
    try store.db.execute("INSERT INTO attachments(id,message,payload) VALUES ('a1',?,'{}')", [.int(message)])
    #expect(try count(store, "tasks") == 1 && count(store, "attachments") == 1)
    try store.delete(chat)
    #expect(try count(store, "tasks") == 0 && count(store, "attachments") == 0)
    #expect(throws: (any Error).self) {
        try store.db.execute("INSERT INTO tasks(id,chat,position,payload) VALUES ('t2',999,0,'{}')")
    }
}

@Test func chatKeysStayOptionalInJSON() throws {
    let decoded = try JSONDecoder().decode(Chat.self, from: Data(#"{"id":1,"title":"","project":null}"#.utf8))
    #expect(decoded == Chat(id: 1, title: ""))
    let message = try JSONDecoder().decode(Message.self, from: Data(
        #"{"id":1,"pinned":false,"role":"user","content":"q","detail":""}"#.utf8))
    #expect(message.created == nil)
}
