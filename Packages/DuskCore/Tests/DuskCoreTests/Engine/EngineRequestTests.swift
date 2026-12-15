// Requests and queries against the engine's state: chats, projects, policy, summaries and
// the checks every request makes.
import Foundation
import Testing
@testable import DuskCore

@Test func offlineNeverFabricatesAnAnswer() async throws {
    let f = try await Fixture()
    let initial = try await f.refresh()
    #expect(initial.messages.isEmpty)
    #expect(await code { try await f.engine.execute(.send(text: "Привет")) } == "dusk.no_provider")
    #expect(try f.store.history(initial.active).isEmpty)
    #expect(f.provider.requests.isEmpty)
    // A new chat is not started while the active one is still empty.
    #expect(try await f.engine.execute(.new).active == initial.active)
    try f.store.append(chat: initial.active, role: "user", content: "Сохранить", detail: "", elapsed: nil)
    let chat = try await f.engine.execute(.new)
    #expect(chat.active != initial.active)
    #expect(try await f.engine.execute(.delete).active == initial.active)
    #expect(try await f.engine.execute(.delete).messages.isEmpty)
}

@Test func theRequestFollowsThePlanThePolicyAndTheProject() async throws {
    let f = try await Fixture()
    try await f.connect { $0.prompt = "system"; $0.termux = false }
    for text in ["first", "second", "third"] {
        f.provider.run { _, _ in "re: \(text)" }
        _ = try await f.engine.execute(.send(text: text))
        _ = try await f.idle()
    }
    let chat = try await f.refresh()
    let project = Project(id: 0, name: "Demo", path: "apps/demo", termux: true, note: "use make")
    _ = try await f.engine.execute(.saveProject(chat: chat.active, project: project))
    _ = try await f.engine.execute(.pin(chat: chat.active, id: chat.messages[0].id, pinned: true))
    #expect(await code { try await f.engine.execute(.pin(chat: 77, id: chat.messages[0].id, pinned: true)) } == "dusk.stale")
    #expect(await code { try await f.engine.execute(.context(chat: 77, policy: .default)) } == "dusk.stale")
    let policy = Policy(turns: 2, threshold: 60, note: "be brief")
    let planned = try await f.engine.execute(.context(chat: chat.active, policy: policy))
    #expect(planned.policy == policy && planned.usage.omitted == 3 && planned.usage.pinned == 1)
    #expect(planned.project?.path == "apps/demo" && planned.shell)

    let estimate = try await f.engine.estimate(chat: chat.active, text: "  three more words \n")
    #expect(estimate.draft == 3 && estimate.history == planned.usage.history && estimate.tools == 7)

    f.provider.run { _, handlers in try await handlers.ask(call(1, "make")) }
    _ = try await f.engine.execute(.send(text: "fourth"))
    let command = try await f.command()
    #expect(command.root == "apps/demo")
    _ = try await f.engine.submit(ToolResult(id: 1, output: String(repeating: "é", count: 5000)))
    let done = try await f.idle()
    #expect(done.messages[6].actions[0].output.unicodeScalars.count == 4096)
    #expect(done.messages[6].actions[0].path == "apps/demo")
    #expect(done.messages[7].content.unicodeScalars.count == 5000)

    let request = try #require(f.provider.requests.last)
    #expect(request.history.map(\.content) == ["first", "third", "re: third", "fourth"])
    #expect(request.trimAt == 60)
    #expect(request.settings.prompt.hasPrefix("system\n\nuse make\n\nbe brief\n\nCurrent date and time: "))
    #expect(request.settings.termux)
    // The stored settings are untouched by what one request needed.
    #expect(done.settings.prompt == "system" && done.settings.termux == false)

    // Nothing but the new message when the policy sends no history.
    _ = try await f.engine.execute(.pin(chat: chat.active, id: chat.messages[0].id, pinned: false))
    _ = try await f.engine.execute(.context(chat: chat.active, policy: Policy(turns: -1, threshold: 0)))
    _ = try await f.engine.execute(.forgetProject(id: 1))
    f.provider.run { _, _ in "alone" }
    _ = try await f.engine.execute(.send(text: "fifth"))
    _ = try await f.idle()
    let bare = try #require(f.provider.requests.last)
    #expect(bare.history.map(\.content) == ["fifth"] && bare.trimAt == 0 && bare.settings.termux == false)
}

@Test func forkProjectsAndChatsFollowTheStore() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, _ in "answer" }
    let first = try await f.engine.execute(.send(text: "question"))
    let done = try await f.idle()
    #expect(await code { try await f.engine.execute(.fork(chat: 55, id: done.messages[0].id, title: "x")) } == "dusk.stale")
    let fork = try await f.engine.execute(.fork(chat: first.active, id: done.messages[0].id, title: "Branch"))
    #expect(fork.active != first.active && fork.messages.map(\.content) == ["question"])
    #expect(fork.chats.first { $0.id == fork.active }?.title == "Branch")

    let saved = try await f.engine.execute(.saveProject(
        chat: fork.active, project: Project(id: 0, name: "Demo", path: "demo", termux: true, note: "")))
    let project = try #require(saved.project)
    // Any chat but the one whose turn runs can move.
    #expect(try await f.engine.execute(.attach(chat: first.active, project: project.id)).chats
        .first { $0.id == first.active }?.project == project.id)
    _ = try await f.engine.execute(.select(id: first.active))
    #expect(try await f.engine.execute(.attach(chat: first.active, project: project.id)).root == "demo")
    #expect(try await f.engine.execute(.attach(chat: first.active, project: nil)).project == nil)
    let forgotten = try await f.engine.execute(.forgetProject(id: project.id))
    #expect(forgotten.projects.isEmpty && forgotten.chats.allSatisfy { $0.project == nil })
    #expect(await code { try await f.engine.execute(.rename(text: "  ")) } == "dusk.empty_title")
    #expect(await code { try await f.engine.execute(.select(id: 404)) } == "dusk.missing_chat")
}

@Test func summarizeAsksWithoutToolsAndOnlyForTheCurrentSetup() async throws {
    let f = try await Fixture()
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: endpoint, model: "test") } == "dusk.stale")
    try await f.connect()
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: endpoint, model: "test") } == "dusk.short_history")
    f.provider.run { _, _ in "answer" }
    _ = try await f.engine.execute(.send(text: "question"))
    _ = try await f.idle()
    #expect(await code { try await f.engine.summarize(chat: 2, endpoint: endpoint, model: "test") } == "dusk.stale")
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: endpoint, model: "old") } == "dusk.stale")
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: "https://old.test", model: "test") } == "dusk.stale")
    let gate = Gate()
    f.provider.run { request, handlers in
        try await gate.wait()
        guard await code({ try await handlers.ask(call(1, "ls")) }) == "dusk.unknown_tool" else { return "tools" }
        return "notes for \(request.history.count) messages"
    }
    async let notes = f.engine.summarize(chat: 1, endpoint: endpoint, model: "test")
    _ = try await eventually { f.provider.requests.count == 2 ? true : nil }
    // The engine answers other requests while the provider writes.
    let meanwhile = try await f.engine.execute(.zoom(percent: 120))
    #expect(meanwhile.settings.zoom == 120 && meanwhile.generating == nil)
    gate.open()
    #expect(try await notes == "notes for 2 messages")
    let request = try #require(f.provider.requests.last)
    #expect(request.settings.prompt == "notes" && !request.settings.terminalTool && request.key == "private-test-key")
    #expect(try await f.refresh().messages.count == 2)
}

@Test func requestsNeedAnOpenDatabaseAndValidValues() async throws {
    let closed = Engine(dependencies: Engine.Dependencies(
        openStore: { _ in throw DuskError("no disk") }, provider: ScriptedProvider(), tokens: WordCounter(),
        planner: SimplePlanner(), markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil }))
    #expect(await code { try await closed.execute(.refresh) } == "dusk.not_open")
    #expect(await code { try await closed.submit(ToolResult(id: 1, output: "")) } == "dusk.not_open")
    #expect(await code { try await closed.estimate(chat: 1, text: "") } == "dusk.not_open")
    #expect(await code { try await closed.models(endpoint: endpoint, key: nil) } == "dusk.not_open")
    #expect(await code { try await closed.execute(.open(path: "x", plugins: "")) } == "no disk")
    #expect(closed.count("one two") == 2 && closed.markdown("a").count == 1)

    let f = try await Fixture()
    #expect(try await f.engine.execute(.open(path: "other", plugins: "")).active == 1)
    #expect(try await f.engine.execute(.poll) == f.refresh())
    for direct: Request in [.count(text: ""), .markdown(text: ""), .estimate(chat: 1, text: ""), .models(endpoint: "", key: nil),
                            .summarize(chat: 1, endpoint: "", model: ""), .diff(before: [:], after: [:], partial: false)] {
        #expect(await code { try await f.engine.execute(direct) } == "dusk.unavailable")
    }
    #expect(await code { try await f.engine.execute(.zoom(percent: 30)) } == "dusk.invalid_zoom")
    #expect(try await f.engine.execute(.zoom(percent: 65)).settings.zoom == 65)
    #expect(await code { try await f.engine.execute(.configure(settings: Settings(effort: "none"), remote: false, key: nil)) }
        == "dusk.invalid_effort")
    #expect(await code { try await f.engine.execute(.configure(settings: Settings(endpoint: endpoint), remote: true, key: nil)) }
        == "dusk.model_required")
    #expect(await code { try await f.engine.submit(ToolResult(id: 1, output: "")) } == "dusk.finished")
    try await f.connect()
    #expect(await code { try await f.engine.execute(.send(text: " \n ")) } == "dusk.empty_message")
    #expect(try await f.engine.execute(.stop).generating == nil)
}

@Test func engineRoutesPureHelpersToItsDependencies() async {
    struct Doubler: TokenCounter { func count(_ text: String) -> Int { text.count * 2 } }
    var dependencies = Engine.Dependencies.live(sealer: { .fixture })
    dependencies.tokens = Doubler()
    dependencies.openStore = { _ in throw DuskError.crash }
    let engine = Engine(dependencies: dependencies)
    #expect(engine.count("abc") == 6)
    #expect(TextStats.count("Я🧑") == 2)
    await #expect(throws: DuskError.notOpen) { try await engine.execute(.refresh) }
    await #expect(throws: DuskError.crash) { try await engine.execute(.open(path: ":memory:", plugins: "")) }
}

@Test func onlyTheThemeRequestChangesTheTheme() async throws {
    let f = try await Fixture()
    let before = try await f.connect()
    let themed = try await f.engine.execute(.theme(id: "solar-dusk", mode: "fixed"))
    #expect(themed.settings.theme == "solar-dusk" && themed.settings.themeMode == "fixed")
    // A settings form opened before the change saves its stale copy.
    var stale = before.settings
    stale.zoom = 125
    let saved = try await f.engine.execute(.configure(settings: stale, remote: true, key: nil))
    #expect(saved.settings.zoom == 125)
    #expect(saved.settings.theme == "solar-dusk" && saved.settings.themeMode == "fixed")
    // Unknown ids and modes fall back instead of being stored.
    let unknown = try await f.engine.execute(.theme(id: "nope", mode: "sideways"))
    #expect(unknown.settings.theme == ThemeCatalog.defaultID && unknown.settings.themeMode == "system")
}
