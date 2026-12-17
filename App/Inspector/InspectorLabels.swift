// What the side panel's list shows for each module: its name, icon and one line.
import DuskCore

extension InspectorModule {
    var title: String {
        switch self {
        case .overview: uiString("module_overview", table: .inspector)
        case .agents: uiString("module_agents", table: .inspector)
        case .files: uiString("files", table: .composer)
        case .changes: uiString("module_changes", table: .inspector)
        case .todo: uiString("module_todo", table: .inspector)
        case .jobs: uiString("module_jobs", table: .inspector)
        }
    }

    var icon: String {
        switch self {
        case .overview: "gauge"
        case .agents: "fork"
        case .files: "folder"
        case .changes: "diff"
        case .todo: "check"
        case .jobs: "terminal_window"
        }
    }

    /// One line under the name: a count or how the module stands; nil says nothing.
    func summary(_ content: InspectorContent, s: Snapshot) -> String? {
        switch self {
        case .overview:
            content.contextPercent.map { uiString("context_share", table: .inspector, $0) }
        case .agents:
            content.agentsAtWork > 0 ? uiPlural("agents_working", count: content.agentsAtWork, table: .inspector)
                : uiPlural("agent_runs", count: content.agents.count, table: .inspector)
        case .files:
            s.project?.name ?? s.chats.first { $0.id == s.active }?.folder
        case .changes:
            uiPlural("changed_files", count: content.changedFiles, table: .inspector)
        case .todo:
            uiString("todo_progress", table: .inspector, content.tasks.done, content.tasks.all)
        case .jobs:
            content.runningJobs > 0 ? uiString("jobs_running", table: .inspector, content.runningJobs) : nil
        }
    }
}
