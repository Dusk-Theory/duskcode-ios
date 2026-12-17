// The side panel's modules, after the original's inspector column
// (clients/desktop/src/columns/inspector): which show for the active chat, in the original's
// order, what their one line counts, and whether one unfolds in place or opens a screen of
// the panel. The app draws them; the words are the app's.
import Foundation

/// A module of the side panel, in the original's order. The original's Screenshots, Git,
/// Plan and Sources have no data on iOS and are left out.
public enum InspectorModule: String, CaseIterable, Sendable, Identifiable {
    /// The chat's context: what the next request is made of.
    case overview
    /// The original's Team: the agents the chat asked (`ask_agent`).
    case agents
    /// The files of the chat's folder and project.
    case files
    /// The original's Touched: the files the chat's steps changed.
    case changes
    /// The chat's task board (`tasks`).
    case todo
    /// The chat's background commands (`Snapshot.jobs`).
    case jobs

    public var id: String { rawValue }

    /// Up to this many open tasks the board unfolds in the list; more open it as a screen
    /// (the original's `IN_PLACE`).
    public static let tasksInPlace = 3
}

/// What the side panel shows for the active chat, read from a snapshot.
public struct InspectorContent: Sendable, Equatable {
    /// The next request's share of the context window in percent; nil while the window is unknown.
    public let contextPercent: Int?
    /// The chat's agents, each under the one that asked it.
    public let agents: [AgentRow]
    /// Distinct files the chat's steps changed.
    public let changedFiles: Int
    /// Some step changed files, or tried to and lost track (`Changes.partial`).
    public let hasChanges: Bool
    public let tasks: TaskProgress
    public let jobs: [JobRecord]
    /// The chat has a project or a session folder to browse.
    public let hasFiles: Bool

    /// `usage` is what the composer counts with the draft; the snapshot's own without it.
    public init(_ s: Snapshot, usage: Usage? = nil) {
        let limit = s.settings.autoLimit
        contextPercent = limit > 0 ? (usage ?? s.usage).total * 100 / limit : nil
        agents = AgentTree.rows(s.agents ?? [])
        let steps = s.messages.flatMap(\.actions).compactMap(\.report.changes)
        changedFiles = Set(steps.flatMap(\.files).map(\.path)).count
        hasChanges = steps.contains { !$0.files.isEmpty || $0.partial }
        tasks = TaskProgress(s.tasks ?? [])
        jobs = s.jobs ?? []
        hasFiles = s.project != nil || s.chats.first { $0.id == s.active }?.folder != nil
    }

    /// The modules with something to show, in order (the original's `has_content`).
    public var modules: [InspectorModule] { InspectorModule.allCases.filter(hasContent) }

    public func hasContent(_ module: InspectorModule) -> Bool {
        switch module {
        // A chat is always shown.
        case .overview: true
        case .agents: !agents.isEmpty
        case .files: hasFiles
        case .changes: hasChanges
        case .todo: tasks.all > 0
        case .jobs: !jobs.isEmpty
        }
    }

    /// A heavy module opens as a screen of the whole panel; a light one unfolds in place.
    /// The board is light while its open tasks fit (`tasksInPlace`).
    public func heavy(_ module: InspectorModule) -> Bool {
        switch module {
        case .overview, .agents, .files: true
        case .todo: tasks.open > InspectorModule.tasksInPlace
        case .changes, .jobs: false
        }
    }

    /// Jobs still running.
    public var runningJobs: Int { jobs.filter(\.running).count }
    /// Agents at work or waiting for a slot.
    public var agentsAtWork: Int { agents.filter(\.record.status.busy).count }
}

/// How far the board is: its steps, or its tasks when no task has steps (the original's
/// Todo line), and how many tasks are still open.
public struct TaskProgress: Sendable, Equatable {
    public let done: Int
    public let all: Int
    public let open: Int

    public init(_ tasks: [AgentTask]) {
        let items = tasks.flatMap(\.items)
        if items.isEmpty {
            done = tasks.filter(\.done).count
            all = tasks.count
        } else {
            done = items.filter(\.done).count
            all = items.count
        }
        open = tasks.filter { !$0.done }.count
    }

    init(done: Int, all: Int, open: Int) {
        self.done = done
        self.all = all
        self.open = open
    }
}
