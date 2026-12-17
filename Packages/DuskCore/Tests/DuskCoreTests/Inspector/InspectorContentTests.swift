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

@Test func agentsListEachUnderItsAskerWithWhatItDoes() {
    func record(_ id: String, parent: String? = nil, status: AgentStatus = .working) -> AgentRecord {
        var record = AgentRecord(id: id, chat: 1, parent: parent, agent: "scout", depth: parent == nil ? 1 : 2,
                                 task: "Map \(id)\nthen report", started: 0)
        record.status = status
        return record
    }
    var busy = record("a")
    busy.current = Command(id: 1, text: "ls src", server: "", timeout: 0)
    var noted = record("c", status: .finished)
    noted.note = "done reading"
    // The child's asker comes later in the book's order; it still stands under it.
    let records = [record("b", parent: "c"), busy, noted, record("d", parent: "gone")]
    let content = InspectorContent(Snapshot(active: 1, agents: records))
    #expect(content.agents.map(\.id) == ["a", "c", "b", "d"])
    #expect(content.agents.map(\.task) == ["Map a", "Map c", "Map b", "Map d"])
    #expect(content.agents.map(\.activity) == ["ls src", nil, nil, nil])
    #expect(content.agentsAtWork == 3)
    #expect(content.hasContent(.agents))
    #expect(!InspectorContent(Snapshot(active: 1)).hasContent(.agents))
    let steps = [step("read_file"), step("read_file", agent: busy.name), step("list_files", agent: "Other-01")]
    let row = content.agents[0]
    #expect(row.steps(in: [Message(role: "user", content: "", actions: steps)]).map(\.tool) == ["read_file"])
}
