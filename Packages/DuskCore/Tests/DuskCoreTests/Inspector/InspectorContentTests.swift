import Testing
@testable import DuskCore

private func step(_ tool: String? = nil, arguments: String? = nil, agent: String? = nil, code: Int? = 0,
                  stopped: Bool = false, changes: Changes? = nil) -> ActivityStep {
    ActivityStep(command: "Ask scout: look around", path: "", output: "", stopped: stopped,
                 report: Report(elapsed: 1200, code: code, changes: changes), tool: tool, arguments: arguments, agent: agent)
}

private func diff(_ path: String) -> FileDiff {
    FileDiff(path: path, kind: "modified", added: 1, removed: 0, patch: "", truncated: false)
}

@Test func aFreshChatShowsOnlyItsOverview() {
    let content = InspectorContent(Snapshot(active: 1, chats: [Chat(id: 1, title: "New")]))
    #expect(content.modules == [.overview])
    #expect(content.contextPercent == nil)
    #expect(content.heavy(.overview))
}

@Test func modulesFollowTheOriginalOrderAndShowOnlyWithContent() {
    let actions = [
        step("edit_file", changes: Changes(files: [diff("a.swift"), diff("b.swift")])),
        step("edit_file", changes: Changes(files: [diff("a.swift")])),
    ]
    var s = Snapshot(active: 1, projects: [Project(id: 9, name: "App", path: "/p", note: "")],
                     chats: [Chat(id: 1, title: "Work", project: 9)],
                     messages: [Message(role: "user", content: "go", actions: actions)],
                     settings: Settings(autoLimit: 1000), usage: Usage(history: 250),
                     tasks: [AgentTask(id: "1", text: "Plan")],
                     jobs: [JobRecord(id: "j", chat: 1, name: "Build", command: "make", status: .running, started: 0)])
    var content = InspectorContent(s)
    #expect(content.modules == [.overview, .files, .changes, .todo, .jobs])
    #expect(content.contextPercent == 25)
    #expect(content.changedFiles == 2)
    #expect(content.runningJobs == 1)

    // The composer's count with the draft wins over the snapshot's.
    content = InspectorContent(s, usage: Usage(history: 500))
    #expect(content.contextPercent == 50)
    s.jobs = nil
    #expect(!InspectorContent(s).hasContent(.jobs))

    s.projects = []
    s.chats = [Chat(id: 1, title: "Work")]
    #expect(!InspectorContent(s).hasContent(.files))
    s.chats = [Chat(id: 1, title: "Work", folder: "chats/1")]
    #expect(InspectorContent(s).hasContent(.files))
}

@Test func theBoardCountsStepsOrTasksAndOpensAsAScreenPastThree() {
    let steps = [AgentTask(id: "1", text: "A", items: [TaskItem(id: "1.1", text: "a", done: true), TaskItem(id: "1.2", text: "b")]),
                 AgentTask(id: "2", text: "B", done: true, items: [TaskItem(id: "2.1", text: "c", done: true)])]
    #expect(TaskProgress(steps) == TaskProgress(done: 2, all: 3, open: 1))
    // A board without steps counts its tasks.
    let plain = (1...4).map { AgentTask(id: "\($0)", text: "T\($0)", done: $0 == 1) }
    #expect(TaskProgress(plain) == TaskProgress(done: 1, all: 4, open: 3))
    let s = Snapshot(active: 1, tasks: plain)
    #expect(!InspectorContent(s).heavy(.todo))
    let more = Snapshot(active: 1, tasks: plain + [AgentTask(id: "5", text: "T5")])
    #expect(InspectorContent(more).heavy(.todo))
    #expect(!InspectorContent(Snapshot(active: 1, tasks: [])).hasContent(.todo))
}

@Test func agentRunsCountTheCallsRecordedBeforeThem() {
    let actions = [
        step("read_file"),
        step("read_file", agent: "scout"),
        step("list_files", agent: "scout"),
        step(AskAgentTool.name, arguments: #"{"agent":"scout","task":"Map the repo\nthen report"}"#),
        step(AskAgentTool.name, arguments: #"{"task":"Review"}"#, code: 1),
        // Cut arguments that no longer parse keep the summary line.
        step(AskAgentTool.name, arguments: #"{"agent":"scout","ta"#, stopped: true),
    ]
    let runs = InspectorContent(Snapshot(active: 1, messages: [Message(role: "user", content: "", actions: actions)])).agentRuns
    #expect(runs.map(\.agent) == ["scout", AgentBrief.general, AgentBrief.general])
    #expect(runs.map(\.task) == ["Map the repo", "Review", "Ask scout: look around"])
    #expect(runs.map(\.calls) == [2, 0, 0])
    #expect(runs.map(\.outcome) == [.done, .failed, .stopped])
    #expect(runs.map(\.id) == [3, 4, 5])
}
