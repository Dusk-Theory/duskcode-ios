// The task board: its rules, the tasks tool through the engine, and where the board lives.
import Foundation
import Testing
@testable import DuskCore

@Test func stepsRunOneAfterAnotherAndAreTimed() throws {
    var board = TaskBoard()
    #expect(try board.add("Fix login", items: ["Read code", "Patch", "Test"], now: 10) == "1")
    #expect(board.current?.id == "1.1" && board.current?.started == 10)
    try board.add("Write docs", items: ["Draft"], now: 20)
    // Only one step runs: the second task waits.
    #expect(board.tasks[1].items[0].started == nil)
    try board.complete("#1.1", now: 30)
    #expect(board.tasks[0].items[0].finished == 30 && board.current?.id == "1.2" && board.current?.started == 30)
    try board.complete("1", now: 40)
    #expect(board.tasks[0].done && board.tasks[0].items.allSatisfy(\.done))
    #expect(board.current?.id == "2.1")
    try board.complete("2.1", now: 50)
    #expect(!board.hasOpen && board.current == nil)
    // New steps open a done task again.
    try board.addItems("2", ["Review"], now: 60)
    #expect(!board.tasks[1].done && board.tasks[1].items.last?.id == "2.2" && board.current?.id == "2.2")
    try board.edit("2.2", text: "  Review\nagain ")
    #expect(board.tasks[1].items.last?.text == "Review again")
    #expect(board.text.contains("[>] Review again #2.2") && board.text.contains("[x] Read code #1.1 took 0s"))
}

@Test func theBoardKeepsItsCaps() throws {
    var board = TaskBoard()
    #expect(throws: ToolFailure.self) { try board.add(" ", items: [], now: 0) }
    #expect(throws: ToolFailure.self) { try board.add(String(repeating: "я", count: 301), items: [], now: 0) }
    #expect(throws: ToolFailure.self) { try board.add("Too many", items: (0...50).map { "s\($0)" }, now: 0) }
    try board.add(String(repeating: "я", count: 300), items: (1...50).map { "s\($0)" }, now: 0)
    #expect(throws: ToolFailure.self) { try board.addItems("1", ["one more"], now: 0) }
    #expect(throws: ToolFailure.self) { try board.add(String(repeating: "Я", count: 300), items: [], now: 0) }
    for n in 2...50 { try board.add("Task \(n)", items: [], now: 0) }
    #expect(throws: ToolFailure.self) { try board.add("Task 51", items: [], now: 0) }
    #expect(throws: ToolFailure.self) { try board.complete("99", now: 0) }
    #expect(throws: ToolFailure.self) { try board.start("1", now: 0) }
    #expect(board.tasks.count == TaskBoard.maxTasks)
}

@Test func theAgentBuildsABoardThatUpdatesLive() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { request, handlers in
        func tasks(_ id: Int64, _ arguments: String) -> Command {
            Command(id: id, text: "tasks", server: endpoint, termux: false, timeout: 10, tool: "tasks", arguments: arguments)
        }
        guard request.tools.contains(where: { $0.name == "tasks" }) else { throw DuskError("no tasks tool") }
        _ = try await handlers.ask(tasks(1, #"{"action":"add","task":"Ship","items":["Build",{"text":"Test"}]}"#))
        return try await handlers.ask(tasks(2, #"{"action":"done","id":"1.1"}"#))
    }
    let updates = try await f.updates()
    _ = try await f.engine.execute(.send(text: "plan"))
    var seen: [[AgentTask]] = []
    for await update in updates {
        guard case let .snapshot(snapshot) = update else { continue }
        seen.append(snapshot.tasks ?? [])
        if snapshot.generating == nil { break }
    }
    // Each call showed the board while the turn still ran.
    #expect(seen.first?.first?.items.map(\.text) == ["Build", "Test"])
    let done = try await f.idle()
    let board = try #require(done.tasks?.first)
    #expect(board.items.map(\.done) == [true, false] && board.items[1].started != nil)
    #expect(done.messages.last?.content.contains("[>] Test #1.2") == true)
    #expect(done.messages[0].actions.map(\.command) == ["Tasks: add Ship", "Tasks: done #1.1"])
    // The next turn starts with the board in its prompt.
    f.provider.run { request, _ in request.settings.prompt }
    _ = try await f.engine.execute(.send(text: "go on"))
    #expect(try await f.idle().messages.last?.content.contains("Your task board for this chat") == true)
}

@Test func theBoardSurvivesARelaunchAndForksCopyIt() throws {
    let path = FileManager.default.temporaryDirectory.appending(path: "dusk-tasks-\(UUID().uuidString).db").path(percentEncoded: false)
    defer { for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
    var board = TaskBoard()
    try board.add("Ship", items: ["Build"], now: 1)
    do {
        let store = try SQLiteStore(path: path)
        let chat = try store.active()
        try store.setTasks(chat: chat, tasks: board.tasks)
        try store.append(chat: chat, role: "user", content: "hi", detail: "", elapsed: nil)
        let fork = try store.fork(chat: chat, through: try store.lastMessage(chat), title: "copy")
        #expect(try store.tasks(chat: fork) == board.tasks)
        try store.setTasks(chat: fork, tasks: [])
        #expect(try store.tasks(chat: chat) == board.tasks)
        #expect(throws: DuskError.missingChat) { try store.setTasks(chat: 999, tasks: board.tasks) }
    }
    let reopened = try SQLiteStore(path: path)
    let first = try #require(try reopened.list().map(\.id).min())
    #expect(try reopened.tasks(chat: first) == board.tasks)
}
