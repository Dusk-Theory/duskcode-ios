// Chat actions by id, project-scoped starts and the relaxed busy guards (NAV-1).
import Foundation
import Testing
@testable import DuskCore

private let project = Project(id: 0, name: "App", path: "app", termux: false, note: "")

@Test func createProjectWhileAnotherChatStreams() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, _ in
        try await gate.wait()
        return "done"
    }
    let first = try await f.engine.execute(.send(text: "long")).active
    let created = try await f.engine.execute(.createProject(project: project))
    #expect(created.active != first && created.generating == first)
    #expect(created.project?.name == "App" && created.messages.isEmpty)
    #expect(await code { try await f.engine.execute(.attach(chat: first, project: created.project?.id)) } == "dusk.busy")
    gate.open()
    let done = try await f.idle()
    #expect(done.active == created.active)
    #expect(try f.store.history(first).map(\.content) == ["long", "done"])
}

@Test func deleteChatOfTheRunningTurnAbortsIt() async throws {
    let f = try await Fixture()
    try await f.connect()
    let cancelled = Flag()
    f.provider.run { _, handlers in
        do {
            return try await handlers.ask(call(1, "ls"))
        } catch {
            cancelled.raise()
            throw error
        }
    }
    let first = try await f.engine.execute(.send(text: "go")).active
    _ = try await f.command()
    let other = try await f.engine.execute(.start(project: nil, temporary: false)).active
    #expect(other != first)
    let deleted = try await f.engine.execute(.deleteChat(id: first))
    #expect(deleted.generating == nil && deleted.active == other)
    #expect(!deleted.chats.contains { $0.id == first })
    _ = try await eventually { cancelled.isRaised ? true : nil }
}

@Test func rowActionsWorkOnChatsThatAreNotActive() async throws {
    let f = try await Fixture()
    let first = try await f.refresh().active
    try f.store.append(chat: first, role: "user", content: "keep", detail: "", elapsed: nil)
    let second = try await f.engine.execute(.new).active
    var state = try await f.engine.execute(.renameChat(id: first, text: " Notes "))
    #expect(state.active == second && state.chats.first { $0.id == first }?.title == "Notes")
    state = try await f.engine.execute(.pinChat(id: first, pinned: true))
    #expect(state.chats.first { $0.id == first }?.pinned == true)
    #expect(await code { try await f.engine.execute(.pinChat(id: 99, pinned: true)) } == "dusk.missing_chat")
    state = try await f.engine.execute(.deleteChat(id: first))
    #expect(state.active == second && state.chats.map(\.id) == [second])
}

@Test func startOpensAChatInTheProjectAndKeepsAnEmptyOne() async throws {
    let f = try await Fixture()
    let saved = try await f.engine.execute(.saveProject(chat: f.refresh().active, project: project))
    let id = try #require(saved.project?.id)
    // The active chat is empty and already in the project.
    #expect(try await f.engine.execute(.start(project: id, temporary: false)).active == saved.active)
    let plain = try await f.engine.execute(.start(project: nil, temporary: false))
    #expect(plain.active != saved.active && plain.project == nil)
    let back = try await f.engine.execute(.start(project: id, temporary: false))
    #expect(back.active != plain.active && back.project?.id == id)
    #expect(await code { try await f.engine.execute(.start(project: 404, temporary: false)) } == "dusk.stale")
}

@Test func theEngineStampsMessagesAndChats() async throws {
    let store = MemoryStore()
    let provider = ScriptedProvider()
    let engine = Engine(dependencies: Engine.Dependencies(
        openStore: { _ in store }, provider: provider, tokens: WordCounter(), planner: SimplePlanner(),
        markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil },
        now: { Date(timeIntervalSince1970: 1_700_000_000) }))
    _ = try await engine.execute(.open(path: ":memory:", plugins: ""))
    _ = try await engine.execute(.configure(settings: Settings(endpoint: endpoint, remoteModel: "m"), remote: true, key: "k"))
    _ = try await engine.execute(.send(text: "hi"))
    let done = try await eventually {
        let state = try await engine.execute(.refresh)
        return state.generating == nil ? state : nil
    }
    #expect(done.messages.map(\.created) == [1_700_000_000_000, 1_700_000_000_000])
    #expect(try await engine.execute(.start(project: nil, temporary: false)).chats.first?.updated == 1_700_000_000_000)
}
