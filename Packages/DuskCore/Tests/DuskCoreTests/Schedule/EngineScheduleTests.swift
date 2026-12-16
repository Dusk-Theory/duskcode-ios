// Scheduled tasks through the engine: drafts and caps, runs, catch-up, and the unattended
// turn that never runs anything that needs the user's yes (D23).
import Foundation
import Testing
@testable import DuskCore

/// An engine on a real store, whose clock the test moves.
private struct ScheduleFixture {
    let provider = ScriptedProvider()
    let engine: Engine
    let clock: TestClock

    /// `access` is the app's default access mode.
    init(tools: ToolCatalog = .standard, access: String = "ask") async throws {
        let clock = TestClock()
        self.clock = clock
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        engine = Engine(dependencies: Engine.Dependencies(
            openStore: { try SQLiteStore(path: $0) }, provider: provider, tokens: WordCounter(), planner: SimplePlanner(),
            markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil }, now: { clock.now }, calendar: calendar,
            tools: tools, services: ToolServices(secrets: MemorySecretStore(), openURL: { _, _ in .declined },
                                                 defaultAccess: { access })))
        _ = try await engine.execute(.open(path: ":memory:", plugins: ""))
    }

    @discardableResult
    func connect() async throws -> Snapshot {
        try await engine.execute(.configure(settings: Settings(endpoint: endpoint, remoteModel: "test", terminalTool: true),
                                            remote: true, key: "private-test-key"))
    }

    /// A project with its first chat; returns the project's id.
    func project() async throws -> Int64 {
        let state = try await engine.execute(.createProject(project: Project(id: 0, name: "Demo", path: "demo", note: "")))
        return state.projects[0].id
    }

    func idle() async throws -> Snapshot {
        try await eventually {
            let state = try await engine.execute(.refresh)
            return state.generating == nil ? state : nil
        }
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    // 2026-11-13 08:00 UTC, a Friday.
    private var current = Date(timeIntervalSince1970: 1_794_556_800)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

private func daily(_ project: Int64, chat: Int64? = nil, title: String = "Morning") -> ScheduleDraft {
    ScheduleDraft(project: project, chat: chat, title: title, prompt: "check the build",
                  repeats: .daily(at: Clock(hour: 9, minute: 0)))
}

@Test func aSavedScheduleGetsItsNextRunAndCanBeChanged() async throws {
    let f = try await ScheduleFixture()
    let project = try await f.project()
    var state = try await f.engine.execute(.saveSchedule(draft: daily(project)))
    let saved = try #require(state.schedules?.first)
    // 09:00 the same day.
    #expect(saved.next == f.clock.now.milliseconds + 3_600_000)
    var draft = daily(project, title: "Evening")
    draft.id = saved.id
    draft.enabled = false
    state = try await f.engine.execute(.saveSchedule(draft: draft))
    #expect(state.schedules?.count == 1 && state.schedules?[0].title == "Evening" && state.schedules?[0].next == nil)
    state = try await f.engine.execute(.deleteSchedule(id: saved.id))
    #expect(state.schedules == nil)
}

@Test func aScheduleNeedsAProjectAndAChatInIt() async throws {
    let f = try await ScheduleFixture()
    let project = try await f.project()
    #expect(await code { try await f.engine.execute(.saveSchedule(draft: daily(999))) } == "dusk.project_required")
    // Chat 1 is the first chat, outside the project.
    #expect(await code { try await f.engine.execute(.saveSchedule(draft: daily(project, chat: 1))) } == "dusk.project_required")
    let temporary = try await f.engine.execute(.start(project: project, temporary: true)).active
    #expect(await code { try await f.engine.execute(.saveSchedule(draft: daily(project, chat: temporary))) }
        == "dusk.project_required")
    var draft = daily(project)
    draft.id = "missing"
    #expect(await code { try await f.engine.execute(.saveSchedule(draft: draft)) } == "dusk.stale")
}

@Test func theTimetableHoldsAtMostAHundredTasks() async throws {
    let f = try await ScheduleFixture()
    let project = try await f.project()
    for _ in 0..<Timetable.maxSchedules { _ = try await f.engine.execute(.saveSchedule(draft: daily(project))) }
    #expect(await code { try await f.engine.execute(.saveSchedule(draft: daily(project))) } == "dusk.too_many_schedules")
    var long = daily(project)
    long.prompt = String(repeating: "x", count: Timetable.maxPromptCharacters + 1)
    #expect(await code { try await f.engine.execute(.saveSchedule(draft: long)) } == "dusk.invalid_schedule")
}

@Test func runningATaskSendsItsPromptInANewChatOfItsProject() async throws {
    let f = try await ScheduleFixture()
    try await f.connect()
    let project = try await f.project()
    let id = try #require(try await f.engine.execute(.saveSchedule(draft: daily(project))).schedules?[0].id)
    let state = try await f.engine.execute(.runSchedule(id: id))
    #expect(state.generating == state.active)
    #expect(state.project?.id == project)
    let done = try await f.idle()
    #expect(done.messages.map(\.content) == ["check the build", "ok"])
    #expect(done.chats.first { $0.id == done.active }?.title == "Morning")
    let task = try #require(done.schedules?[0])
    #expect(task.lastChat == done.active && task.last == f.clock.now.milliseconds)
    // It was not due: its time stays.
    #expect(task.next == f.clock.now.milliseconds + 3_600_000)
    #expect(f.provider.requests[0].settings.prompt.contains(Engine.unattendedNote))
}

@Test func catchUpStartsOneDueTaskAndLeavesTheSelectedChatAlone() async throws {
    let f = try await ScheduleFixture()
    try await f.connect()
    let project = try await f.project()
    let first = try await f.engine.execute(.saveSchedule(draft: daily(project, title: "One")))
    let selected = first.active
    _ = try await f.engine.execute(.saveSchedule(draft: daily(project, title: "Two")))
    let gate = Gate()
    f.provider.run { _, _ in
        try await gate.wait()
        return "done"
    }
    // Three days later, past 09:00: each missed three runs.
    f.clock.advance(3 * 86_400 + 2 * 3600)
    var state = try await f.engine.execute(.runDue)
    #expect(state.active == selected)
    #expect(state.generating != nil && state.generating != selected)
    let away = try #require(state.away)
    #expect(away.count == 1 && away[0].missed == 4 && away[0].chat == state.generating)
    // While it runs the other waits.
    state = try await f.engine.execute(.runDue)
    #expect(state.away?.count == 1)
    gate.open()
    _ = try await f.idle()
    state = try await f.engine.execute(.runDue)
    #expect(state.away?.map(\.title).sorted() == ["One", "Two"])
    _ = try await f.idle()
    state = try await f.engine.execute(.runDue)
    // Both moved on to tomorrow 09:00.
    let tomorrow = f.clock.now.milliseconds + 23 * 3_600_000
    #expect(state.schedules?.map(\.next) == [tomorrow, tomorrow])
    state = try await f.engine.execute(.dismissAway)
    #expect(state.away == nil)
}

@Test func aTaskThatCannotStartIsReportedAndMovesOn() async throws {
    let f = try await ScheduleFixture()
    let project = try await f.project()
    _ = try await f.engine.execute(.saveSchedule(draft: daily(project)))
    let chats = try await f.engine.execute(.refresh).chats.count
    f.clock.advance(2 * 3600)
    let state = try await f.engine.execute(.runDue)
    #expect(state.away?[0].error == "dusk.no_provider")
    #expect(state.generating == nil && state.chats.count == chats)
    #expect(state.schedules?[0].next == f.clock.now.milliseconds + 23 * 3_600_000)
}

@Test func aSingleRunSwitchesItselfOffOnceItRan() async throws {
    let f = try await ScheduleFixture()
    try await f.connect()
    let project = try await f.project()
    let at = f.clock.now.milliseconds + 600_000
    _ = try await f.engine.execute(.saveSchedule(draft: ScheduleDraft(project: project, prompt: "once", repeats: .once(at: at))))
    f.clock.advance(3600)
    _ = try await f.engine.execute(.runDue)
    let state = try await f.idle()
    let task = try #require(state.schedules?[0])
    #expect(!task.enabled && task.next == nil && task.lastChat != nil)
}

@Test func anUnattendedTurnRefusesEverythingThatWouldAsk() async throws {
    let echo = EchoTool()
    let writer = EchoTool(name: "write", access: .write)
    // The default is Full access, but this chat chose Auto-run: nobody is there to ask.
    let f = try await ScheduleFixture(tools: ToolCatalog([TerminalTool(), echo, writer]), access: "bypass")
    try await f.connect()
    let project = try await f.project()
    let chat = try await f.engine.execute(.refresh).active
    _ = try await f.engine.execute(.context(chat: chat, policy: Policy(access: "run")))
    let id = try #require(try await f.engine.execute(.saveSchedule(draft: daily(project, chat: chat))).schedules?[0].id)
    f.provider.run { request, handlers in
        guard request.tools.map(\.name) == ["echo"] else { throw DuskError("only reading tools are offered") }
        let shell = try await handlers.ask(Command(id: 1, text: "rm -rf .", server: endpoint, timeout: 10))
        let listing = try await handlers.ask(Command(id: 2, text: "ls", server: endpoint, timeout: 10))
        let write = try await handlers.ask(Command(id: 3, text: "write", server: endpoint, timeout: 10,
                                                   tool: "write", arguments: #"{"text":"x"}"#))
        let read = try await handlers.ask(Command(id: 4, text: "echo", server: endpoint, timeout: 10,
                                                  tool: "echo", arguments: #"{"text":"hi"}"#))
        return [shell, listing, write, read].joined(separator: "|")
    }
    _ = try await f.engine.execute(.runSchedule(id: id))
    let done = try await f.idle()
    let refusal = ToolGate.unattendedRefusal
    #expect(done.messages.last?.content == [refusal, refusal, refusal, "echo: hi"].joined(separator: "|"))
    #expect(done.messages.first { $0.role == "user" }?.actions.map(\.report.code) == [1, 1, 1, 0])
    #expect(writer.runs.value == 0 && echo.runs.value == 1)
    #expect(done.command == nil)
}

/// A dynamic source like the MCP servers, whose tools are all `.network`.
private struct NetworkSource: ToolSource {
    let remote = EchoTool(name: "srv__echo", access: .network)
    func tools(_ settings: Settings) -> [any AgentTool] { [remote] }
    func tool(named name: String) -> (any AgentTool)? { name == remote.name ? remote : nil }
    func prepare(_ settings: Settings, services: ToolServices) async {}
}

@Test func anUnattendedTurnIsOfferedNoSourceToolsOutsideFullAccess() {
    let catalog = ToolCatalog([EchoTool()], source: NetworkSource())
    let settings = Settings(terminalTool: true)
    #expect(catalog.specs(settings).map(\.name) == ["echo", "srv__echo"])
    #expect(catalog.specs(settings, unattended: true).map(\.name) == ["echo"])
    #expect(catalog.specs(settings, origin: .source, unattended: true).isEmpty)
    #expect(catalog.specs(settings, unattended: true, mode: "run").map(\.name) == ["echo"])
    #expect(catalog.specs(settings, unattended: true, mode: "bypass").map(\.name) == ["echo", "srv__echo"])
}

@Test func theGateRefusesUnattendedCallsOutsideFullAccess() {
    for mode in ["ask", "run", ""] {
        for access in [ToolAccess.write, .network, .shell] {
            #expect(ToolGate.decide(access, mode: mode, unattended: true) == .refuse)
        }
        #expect(ToolGate.decide(.read, mode: mode, unattended: true) == .allow)
    }
    for access in ToolAccess.allCases { #expect(ToolGate.decide(access, mode: "bypass", unattended: true) == .allow) }
    #expect(ToolGate.decide(.write, mode: "bypass") == .allow)
    #expect(ToolGate.mode(default: "bypass", chat: nil) == "bypass")
    #expect(ToolGate.mode(default: "bypass", chat: "ask") == "ask")
    #expect(ToolGate.mode(default: "run", chat: "everything") == "run")
}

@Test func anUnattendedTurnInFullAccessRunsWhatTheChatWould() async throws {
    let echo = EchoTool()
    let writer = EchoTool(name: "write", access: .write)
    let f = try await ScheduleFixture(tools: ToolCatalog([TerminalTool(), echo, writer]), access: "bypass")
    try await f.connect()
    let project = try await f.project()
    let id = try #require(try await f.engine.execute(.saveSchedule(draft: daily(project))).schedules?[0].id)
    f.provider.run { request, handlers in
        guard request.tools.map(\.name) == ["terminal", "echo", "write"] else { throw DuskError("every tool is offered") }
        let shell = try await handlers.ask(Command(id: 1, text: "make", server: endpoint, timeout: 10))
        let write = try await handlers.ask(Command(id: 2, text: "write", server: endpoint, timeout: 10,
                                                   tool: "write", arguments: #"{"text":"x"}"#))
        return [shell, write].joined(separator: "|")
    }
    _ = try await f.engine.execute(.runSchedule(id: id))
    // Both reach the app, whose gate runs them without asking in Full access.
    let command = try await eventually { try await f.engine.execute(.refresh).command }
    #expect(command.isTerminal && command.unattended && command.text == "make")
    _ = try await f.engine.execute(.toolResult(ToolResult(id: command.id, output: "built")))
    let native = try await eventually { try await f.engine.execute(.refresh).command.flatMap { $0.id == 2 ? $0 : nil } }
    #expect(native.unattended && native.accessClass == .write)
    _ = try await f.engine.execute(.approveTool(id: 2))
    let done = try await f.idle()
    #expect(done.messages.last?.content == "built|echo: x")
    #expect(writer.runs.value == 1)
    #expect(f.provider.requests[0].settings.prompt.contains(Engine.unattendedFullNote))
    #expect(!f.provider.requests[0].settings.prompt.contains(Engine.unattendedNote))
}

@Test func askSendsUntrustedTextOnlyWithAProject() async throws {
    let f = try await ScheduleFixture()
    try await f.connect()
    let project = try await f.project()
    #expect(await code { try await f.engine.execute(.ask(project: 999, text: "hi")) } == "dusk.project_required")
    #expect(await code { try await f.engine.execute(.ask(project: project, text: "  ")) } == "dusk.invalid_schedule")
    let long = String(repeating: "x", count: Timetable.maxPromptCharacters + 1)
    #expect(await code { try await f.engine.execute(.ask(project: project, text: long)) } == "dusk.invalid_schedule")
    let state = try await f.engine.execute(.ask(project: project, text: " summarize the repo "))
    #expect(state.generating == state.active && state.project?.id == project)
    let done = try await f.idle()
    #expect(done.messages.first?.content == "summarize the repo")
    #expect(f.provider.requests.last?.settings.prompt.contains(Engine.unattendedNote) == true)
}

@Test func scheduleRequestsKeepTheirWireShape() throws {
    let requests: [Request] = [
        .saveSchedule(draft: daily(3, chat: 4)), .deleteSchedule(id: "a"), .runSchedule(id: "b"), .runDue,
        .ask(project: 2, text: "hi"), .dismissAway,
    ]
    for request in requests {
        let data = try JSONEncoder().encode(request)
        #expect(try JSONDecoder().decode(Request.self, from: data) == request)
    }
}
