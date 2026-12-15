import Foundation
import Testing
@testable import DuskCore

private func temporaryPath(_ name: String) -> String {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("dusk-\(name)-\(UUID().uuidString).db").path
}

private func remove(_ path: String) {
    for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
}

private func expectError(_ expected: DuskError, _ body: () throws -> Void) {
    #expect(throws: expected) { try body() }
}

private let activity = ActivityStep(command: "pwd", termux: true, path: "demo", output: "private output",
                                    stopped: false, report: Report())

// MARK: Ports of the Rust tests

@Test func migrateLegacyBudgetsOnlyOnce() throws {
    let path = temporaryPath("budget")
    defer { remove(path) }
    #expect(try SQLiteStore(path: path).settings().steps == 0)
    for (old, expected) in [(4, 0), (100, 0), (0, 0), (12, 12), (500, 500)] {
        do {
            let store = try SQLiteStore(path: path)
            try store.configure(Settings(zoom: 125, steps: old))
            try store.db.batch("PRAGMA user_version = 3")
        }
        do {
            // The first launch of a version with sealing: the key is new.
            let store = try SQLiteStore(path: path, sealer: .adoptingFixture)
            #expect(try store.settings().steps == expected)
            #expect(try store.settings().zoom == 125)
            try store.configure(Settings(steps: old))
        }
        #expect(try SQLiteStore(path: path).settings().steps == old)
    }
}

@Test func migratePinAndForkOnlyThroughSelectedMessage() throws {
    let path = temporaryPath("migrate")
    defer { remove(path) }
    do {
        let legacy = try SQLiteConnection(path: path)
        try legacy.batch(Schema.base)
        try legacy.batch("""
            ALTER TABLE messages ADD COLUMN elapsed INTEGER;
            PRAGMA user_version=1;
            INSERT INTO chats(title) VALUES ('Original');
            INSERT INTO preferences VALUES(1,1,'{}');
            INSERT INTO messages(chat,role,content,detail,elapsed) VALUES
            (1,'user','First','',NULL),(1,'assistant','**Reply**','info',45),(1,'user','Later','',NULL);
            """)
    }
    do {
        let store = try SQLiteStore(path: path)
        #expect(try !store.history(1)[1].pinned)
        try store.pin(chat: 1, message: 2, pinned: true)
    }
    let store = try SQLiteStore(path: path)
    #expect(try store.db.userVersion == 5)
    expectError(.stale) { try store.fork(chat: 1, through: 99, title: "invalid") }
    let branch = try store.fork(chat: 1, through: 2, title: "Branch")
    #expect(try store.active() == branch)
    #expect(try store.list().count == 2)
    let copy = try store.history(branch)
    #expect(copy.count == 2)
    #expect(copy[1].elapsed == 45)
    #expect(copy[1].pinned && copy[1].content == "**Reply**" && copy[1].detail == "info")
    expectError(.stale) { try store.pin(chat: branch, message: 2, pinned: false) }
    try store.pin(chat: branch, message: copy[1].id, pinned: false)
    #expect(try store.history(1)[1].pinned)
    #expect(try store.history(1).count == 3)
    // Legacy '{}' preferences decode to defaults.
    #expect(try store.settings() == Settings.default)
}

@Test func persistsHistoryAndActiveChatAcrossReopen() throws {
    let path = temporaryPath("reopen")
    defer { remove(path) }
    let id: Int64
    do {
        let store = try SQLiteStore(path: path)
        id = try store.newChat()
        try store.append(chat: id, role: "user", content: "Тест", detail: "", elapsed: nil)
        try store.append(chat: id, role: "assistant", content: "Готово", detail: "", elapsed: 1423)
    }
    let store = try SQLiteStore(path: path)
    #expect(try store.active() == id)
    #expect(try store.list().count == 2)
    #expect(try store.history(id)[0].content == "Тест")
    #expect(try store.history(id)[0].elapsed == nil)
    #expect(try store.history(id)[1].elapsed == 1423)
}

@Test func foldersFollowBranchesAndForgettingPreservesHistory() throws {
    let store = try SQLiteStore(path: ":memory:")
    let chat = try store.active()
    try store.saveProject(chat: chat, project: Project(id: 0, name: "Example", path: "demo", termux: true, note: "Kotlin"))
    let project = try #require(try store.projectID(chat: chat))
    try store.setPolicy(chat: chat, policy: Policy(turns: 3))
    try store.append(chat: chat, role: "user", content: "hello", detail: "", elapsed: nil)
    let message = try store.lastMessage(chat)
    try store.record(message: message, activity: activity)
    let fork = try store.fork(chat: chat, through: message, title: "branch")
    #expect(try store.projectID(chat: fork) == project)
    #expect(try store.policy(chat: fork).turns == 3)
    #expect(try store.history(fork)[0].actions[0].command == "pwd")
    let next = try store.newChat()
    #expect(try store.projectID(chat: next) == project)
    try store.forgetProject(project)
    #expect(try store.projectID(chat: fork) == nil)
    #expect(try store.history(chat)[0].actions[0].output == "private output")
}

// MARK: Opening

@Test func freshStoreHasDefaultsAndOneActiveEmptyChat() throws {
    let store = try SQLiteStore(path: ":memory:")
    #expect(try store.settings() == Settings.default)
    let chats = try store.list()
    #expect(chats == [Chat(id: 1, title: "")])
    #expect(try store.active() == 1)
    #expect(try store.history(1).isEmpty)
    #expect(try store.projects().isEmpty)
    #expect(try store.policy(chat: 1) == .default)
    #expect(try store.db.userVersion == 5)
}

@Test func reopeningDoesNotAddChatsOrResetSettings() throws {
    let path = temporaryPath("again")
    defer { remove(path) }
    try SQLiteStore(path: path).configure(Settings(zoom: 150))
    let store = try SQLiteStore(path: path)
    #expect(try store.list().count == 1)
    #expect(try store.settings().zoom == 150)
}

@Test func storedSettingsUseCamelCaseKeysAndMissingKeysTakeDefaults() throws {
    let path = temporaryPath("keys")
    defer { remove(path) }
    let store = try SQLiteStore(path: path)
    try store.configure(Settings(endpoint: "https://host/v1", remoteModel: "m", commandTimeout: 45))
    let raw = try store.db.row("SELECT settings FROM preferences") { try $0.string(0) }
    #expect(raw.contains("\"remoteModel\":\"m\""))
    #expect(raw.contains("\"endpoint\":\"https://host/v1\""))
    #expect(raw.contains("\"commandTimeout\":45"))
    // Written by a version before sealing, adopted on the first launch with a key.
    try store.db.execute("UPDATE preferences SET settings=?", [.text(#"{"zoom":80,"unknown":1}"#)])
    let settings = try SQLiteStore(path: path, sealer: .adoptingFixture).settings()
    #expect(settings.zoom == 80)
    #expect(settings.prompt == Settings.defaultPrompt)
}

@Test func foreignKeysAreEnforced() throws {
    let store = try SQLiteStore(path: ":memory:")
    #expect(throws: (any Error).self) {
        try store.append(chat: 99, role: "user", content: "x", detail: "", elapsed: nil)
    }
    #expect(throws: (any Error).self) { try store.record(message: 99, activity: activity) }
}

// MARK: Chats

@Test func listOrdersByNewestMessageWithEmptyChatsFirst() throws {
    let store = try SQLiteStore(path: ":memory:")
    let a = try store.active()
    let b = try store.newChat()
    let c = try store.newChat()
    try store.append(chat: a, role: "user", content: "a", detail: "", elapsed: nil)
    try store.append(chat: b, role: "user", content: "b", detail: "", elapsed: nil)
    try store.append(chat: a, role: "assistant", content: "a2", detail: "", elapsed: 1)
    let d = try store.newChat()
    #expect(try store.list().map(\.id) == [d, c, a, b])
}

@Test func selectRequiresAnExistingChat() throws {
    let store = try SQLiteStore(path: ":memory:")
    let second = try store.newChat()
    try store.select(1)
    #expect(try store.active() == 1)
    expectError(.missingChat) { try store.select(42) }
    #expect(try store.active() == 1)
    try store.select(second)
    #expect(try store.active() == second)
}

@Test func renameTrimsAndRejectsBlankTitles() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.rename(1, title: "  Plan \n")
    #expect(try store.list()[0].title == "Plan")
    expectError(.emptyTitle) { try store.rename(1, title: " \t\n") }
    #expect(try store.list()[0].title == "Plan")
}

@Test func firstUserMessageTitlesAnUntitledChat() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.append(chat: 1, role: "assistant", content: "ignored", detail: "", elapsed: 1)
    #expect(try store.list()[0].title == "")
    let long = String(repeating: "я", count: 60) + "\nsecond line"
    try store.append(chat: 1, role: "user", content: long, detail: "", elapsed: nil)
    #expect(try store.list()[0].title == String(repeating: "я", count: 48))
    try store.append(chat: 1, role: "user", content: "later", detail: "", elapsed: nil)
    #expect(try store.list()[0].title == String(repeating: "я", count: 48))

    let other = try store.newChat()
    try store.rename(other, title: "Kept")
    try store.append(chat: other, role: "user", content: "hello", detail: "", elapsed: nil)
    #expect(try store.list().first { $0.id == other }?.title == "Kept")
}

@Test func titleTakesTheFirstLineByScalars() {
    #expect(SQLiteStore.title(from: "") == "")
    #expect(SQLiteStore.title(from: "one\r\ntwo") == "one")
    #expect(SQLiteStore.title(from: "\nsecond") == "")
    #expect(SQLiteStore.title(from: "short") == "short")
    #expect(SQLiteStore.title(from: "e\u{301}").unicodeScalars.count == 2)
    let flags = String(repeating: "🇷🇺", count: 30)
    #expect(SQLiteStore.title(from: flags).unicodeScalars.count == 48)
}

@Test func deleteCascadesAndKeepsOneActiveChat() throws {
    let store = try SQLiteStore(path: ":memory:")
    let first = try store.active()
    try store.append(chat: first, role: "user", content: "hi", detail: "", elapsed: nil)
    try store.record(message: try store.lastMessage(first), activity: activity)
    let second = try store.newChat()
    let third = try store.newChat()
    try store.select(first)

    try store.delete(second)
    #expect(try store.active() == first)
    #expect(try store.list().map(\.id).sorted() == [first, third])

    try store.delete(first)
    #expect(try store.active() == third)
    let orphans = try store.db.row("SELECT (SELECT COUNT(*) FROM messages)+(SELECT COUNT(*) FROM actions)") {
        try $0.int64(0)
    }
    #expect(orphans == 0)

    try store.delete(third)
    let chats = try store.list()
    #expect(chats.count == 1)
    #expect(chats[0].title == "")
    #expect(try store.active() == chats[0].id)
    #expect(chats[0].id > third) // AUTOINCREMENT never reuses ids
}

@Test func deletingAMissingChatChangesNothing() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.delete(77)
    #expect(try store.list().count == 1)
    #expect(try store.active() == 1)
}

// MARK: Messages

@Test func historyKeepsDetailElapsedPinsAndActionsInOrder() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.append(chat: 1, role: "user", content: "go", detail: "", elapsed: nil)
    let user = try store.lastMessage(1)
    let second = ActivityStep(command: "ls", termux: false, path: "", output: "a\nb", stopped: true,
        report: Report(elapsed: 12, code: 0, changes: Changes(files: [
            FileDiff(path: "a.txt", kind: "added", added: 1, removed: 0, patch: "+a\n", truncated: false),
        ], partial: true)))
    try store.record(message: user, activity: activity)
    try store.record(message: user, activity: second)
    try store.append(chat: 1, role: "assistant", content: "done", detail: "dusk.meter:1:2:3", elapsed: 900)
    try store.pin(chat: 1, message: try store.lastMessage(1), pinned: true)

    let history = try store.history(1)
    #expect(history.count == 2)
    #expect(history[0].actions == [activity, second])
    #expect(history[0].elapsed == nil && !history[0].pinned)
    #expect(history[1].detail == "dusk.meter:1:2:3")
    #expect(history[1].elapsed == 900 && history[1].pinned)
    #expect(history[1].actions.isEmpty)
}

@Test func actionsWrittenByRustDecode() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.append(chat: 1, role: "user", content: "go", detail: "", elapsed: nil)
    let payload = #"{"command":"pwd","termux":false,"path":"p","output":"o","stopped":false,"report":{"elapsed":5,"code":null,"changes":null}}"#
    try store.db.execute("INSERT INTO actions(message,payload) VALUES(?,?)", [.int(try store.lastMessage(1)), .text(payload)])
    let step = try #require(try store.history(1).first?.actions.first)
    #expect(step.report == Report(elapsed: 5))
    #expect(step.path == "p")
}

@Test func lastMessageOfAnEmptyChatFails() throws {
    let store = try SQLiteStore(path: ":memory:")
    #expect(throws: (any Error).self) { try store.lastMessage(1) }
}

@Test func textWithNulAndUnicodeRoundTrips() throws {
    let store = try SQLiteStore(path: ":memory:")
    let content = "a\u{0}b — 日本 🇷🇺 e\u{301}"
    try store.append(chat: 1, role: "assistant", content: content, detail: "", elapsed: 0)
    #expect(try store.history(1)[0].content == content)
}

@Test func forkCopiesActionsOfCopiedMessagesOnly() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.setPolicy(chat: 1, policy: Policy(turns: 2, threshold: 0, note: "n"))
    try store.append(chat: 1, role: "user", content: "one", detail: "", elapsed: nil)
    let first = try store.lastMessage(1)
    try store.record(message: first, activity: activity)
    try store.append(chat: 1, role: "assistant", content: "r1", detail: "", elapsed: 3)
    let reply = try store.lastMessage(1)
    try store.append(chat: 1, role: "user", content: "two", detail: "", elapsed: nil)
    let later = try store.lastMessage(1)
    try store.record(message: later, activity: ActivityStep(command: "later", termux: false, path: "", output: "", stopped: false))

    let fork = try store.fork(chat: 1, through: reply, title: "Fork")
    #expect(try store.active() == fork)
    #expect(try store.list().first { $0.id == fork }?.title == "Fork")
    #expect(try store.policy(chat: fork) == Policy(turns: 2, threshold: 0, note: "n"))
    #expect(try store.projectID(chat: fork) == nil)
    let copy = try store.history(fork)
    #expect(copy.map(\.content) == ["one", "r1"])
    #expect(copy[0].actions == [activity])
    #expect(copy[1].actions.isEmpty)
    #expect(try store.history(1)[2].actions.map(\.command) == ["later"])
    // Forking another chat's message id is stale and leaves nothing behind.
    expectError(.stale) { try store.fork(chat: fork, through: later, title: "x") }
    #expect(try store.list().count == 2)
    #expect(try store.active() == fork)
}

// MARK: Projects

@Test func projectsAreSortedCaseInsensitivelyAndDuplicatesRejected() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.saveProject(chat: 1, project: Project(id: 0, name: "beta", path: "b", termux: false, note: ""))
    try store.saveProject(chat: 1, project: Project(id: 0, name: "  Alpha ", path: "a/x", termux: false, note: ""))
    // Same path, other shell: allowed.
    try store.saveProject(chat: 1, project: Project(id: 0, name: "Gamma", path: "b", termux: true, note: ""))
    expectError(.duplicateProject) {
        try store.saveProject(chat: 1, project: Project(id: 0, name: "Dup", path: "b", termux: false, note: ""))
    }
    let projects = try store.projects()
    #expect(projects.map(\.name) == ["Alpha", "beta", "Gamma"])
    // A new project is attached to the chat it was created from.
    #expect(try store.projectID(chat: 1) == projects[2].id)
}

@Test func updatingAProjectChangesOnlyNameAndNote() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.saveProject(chat: 1, project: Project(id: 0, name: "One", path: "one", termux: false, note: "a"))
    var project = try store.projects()[0]
    let other = try store.newChat()
    try store.attach(chat: other, project: nil)
    project.name = " Renamed "
    project.note = "b"
    try store.saveProject(chat: other, project: project)
    #expect(try store.projects() == [Project(id: project.id, name: "Renamed", path: "one", termux: false, note: "b")])
    #expect(try store.projectID(chat: other) == nil)
    var moved = project
    moved.path = "two"
    expectError(.stale) { try store.saveProject(chat: 1, project: moved) }
    var switched = project
    switched.termux = true
    expectError(.stale) { try store.saveProject(chat: 1, project: switched) }
}

@Test func projectValidationMatchesRust() throws {
    let store = try SQLiteStore(path: ":memory:")
    func invalid(_ name: String = "n", path: String = "p", note: String = "") {
        expectError(.invalidProject) {
            try store.saveProject(chat: 1, project: Project(id: 0, name: name, path: path, termux: false, note: note))
        }
    }
    invalid(" ")
    invalid(String(repeating: "x", count: 321))
    invalid(String(repeating: "я", count: 161)) // 322 bytes
    invalid(note: String(repeating: "x", count: Limits.noteCharacters + 1))
    invalid(path: "")
    invalid(path: "/abs")
    invalid(path: "a/")
    invalid(path: "a//b")
    invalid(path: "./a")
    invalid(path: "a/..")
    invalid(path: "a\tb")
    invalid(path: "a\u{85}b")
    invalid(path: String(repeating: "x", count: 513))
    #expect(try store.projects().isEmpty)
    try store.saveProject(chat: 1, project: Project(id: 0, name: String(repeating: "x", count: 320),
        path: "ok/.hidden/a..b/" + String(repeating: "x", count: 496), termux: false,
        note: String(repeating: "x", count: Limits.noteCharacters)))
    #expect(try store.projects().count == 1)
}

// MARK: Note limit (12000 characters on write)

@Test func noteLimitCountsCharactersNotBytes() throws {
    #expect(Limits.noteCharacters == 12_000)
    let store = try SQLiteStore(path: ":memory:")
    // 12000 two-byte letters and 12000 flags (8 bytes each) are within the limit.
    for (index, unit) in ["ж", "🇷🇺"].enumerated() {
        let note = String(repeating: unit, count: 12_000)
        try store.saveProject(chat: 1, project: Project(id: 0, name: "P\(index)", path: "p\(index)", termux: false, note: note))
        try store.setPolicy(chat: 1, policy: Policy(note: note))
        #expect(try store.policy(chat: 1).note == note)
    }
    #expect(try store.projects().map(\.note.count) == [12_000, 12_000])
    let over = String(repeating: "x", count: 12_001)
    expectError(.invalidProject) {
        try store.saveProject(chat: 1, project: Project(id: 0, name: "Q", path: "q", termux: false, note: over))
    }
    var project = try store.projects()[0]
    project.note = over
    expectError(.invalidProject) { try store.saveProject(chat: 1, project: project) }
    expectError(.invalidLimits) { try store.setPolicy(chat: 1, policy: Policy(note: over)) }
    #expect(try store.projects().map(\.note.count) == [12_000, 12_000])
}

@Test func notesStoredBeforeTheLimitStillLoad() throws {
    let path = temporaryPath("notes")
    defer { remove(path) }
    let legacy = try SQLiteStore(path: path)
    let long = String(repeating: "x", count: 64_000)
    try legacy.db.execute("INSERT INTO projects(name,path,termux,note) VALUES('Old','old',0,?)", [.text(long)])
    try legacy.db.execute("UPDATE chats SET policy=? WHERE id=1",
                          [.text(#"{"turns":3,"threshold":85,"note":""# + long + #""}"#)])
    // Stored by a version before sealing: adopted on the first launch with a key.
    let store = try SQLiteStore(path: path, sealer: .adoptingFixture)
    #expect(try store.projects().map(\.note) == [long])
    #expect(try store.policy(chat: 1).note == long)
}

@Test func attachChecksChatAndProject() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.saveProject(chat: 1, project: Project(id: 0, name: "P", path: "p", termux: false, note: ""))
    let project = try #require(try store.projectID(chat: 1))
    try store.attach(chat: 1, project: nil)
    #expect(try store.projectID(chat: 1) == nil)
    try store.attach(chat: 1, project: project)
    #expect(try store.projectID(chat: 1) == project)
    expectError(.stale) { try store.attach(chat: 1, project: project + 10) }
    expectError(.stale) { try store.attach(chat: 50, project: nil) }
    #expect(try store.projectID(chat: 1) == project)
    #expect(try store.list()[0].project == project)
    #expect(throws: (any Error).self) { try store.projectID(chat: 50) }
}

// MARK: Policy

@Test func policyValidationAndStorage() throws {
    let store = try SQLiteStore(path: ":memory:")
    for policy in [Policy(turns: -2), Policy(turns: 10001), Policy(threshold: 49), Policy(threshold: 96),
                   Policy(threshold: 10), Policy(note: String(repeating: "ж", count: Limits.noteCharacters + 1))] {
        expectError(.invalidLimits) { try store.setPolicy(chat: 1, policy: policy) }
    }
    #expect(try store.policy(chat: 1) == .default)
    for policy in [Policy(turns: -1, threshold: 0), Policy(turns: 10000, threshold: 50),
                   Policy(turns: 0, threshold: 95, note: String(repeating: "x", count: Limits.noteCharacters))] {
        try store.setPolicy(chat: 1, policy: policy)
        #expect(try store.policy(chat: 1) == policy)
    }
    let raw = try store.db.row("SELECT policy FROM chats WHERE id=1") { try $0.string(0) }
    #expect(raw.hasPrefix("{") && raw.contains("\"turns\":0") && raw.contains("\"threshold\":95"))
}

// MARK: Concurrency

@Test func concurrentCallsAreSerialized() async throws {
    let store = try SQLiteStore(path: ":memory:")
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<200 {
            group.addTask {
                try? store.append(chat: 1, role: "user", content: "m\(index)", detail: "", elapsed: nil)
                _ = try? store.history(1)
            }
        }
    }
    #expect(try store.history(1).count == 200)
}

@Test func createProjectAddsTheProjectAndAChatInOneStep() throws {
    let store = try SQLiteStore(path: ":memory:")
    let chat = try store.createProject(Project(id: 0, name: " App ", path: "app", termux: false, note: ""), created: 5)
    #expect(try store.active() == chat && chat != 1)
    let project = try #require(try store.projects().first)
    #expect(project.name == "App")
    #expect(try store.projectID(chat: chat) == project.id)
    #expect(try store.projectID(chat: 1) == nil)
    // A duplicate or invalid project leaves no chat behind.
    expectError(.duplicateProject) { try store.createProject(Project(id: 0, name: "B", path: "app", termux: false, note: ""), created: 6) }
    expectError(.invalidProject) { try store.createProject(Project(id: 0, name: "C", path: "../x", termux: false, note: ""), created: 6) }
    #expect(try store.list().count == 2)
    #expect(try store.active() == chat)
    try store.pinChat(1, pinned: true)
    #expect(try store.list().map(\.id) == [1, chat])
    expectError(.missingChat) { try store.pinChat(99, pinned: true) }
}
