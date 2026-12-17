// What a module shows: unfolded under its row, as tall as `ModuleBody.tall` at most, or as
// the panel's screen.
import DuskCore
import SwiftUI

/// A light module's body under its row. Past `tall` it scrolls inside, so the modules
/// under it stay in reach.
struct ModuleBody: View {
    let module: InspectorModule
    let s: Snapshot
    let vm: ChatViewModel
    let content: InspectorContent

    static let tall: CGFloat = 360

    var body: some View {
        BoundedScroll(maxHeight: Self.tall) {
            VStack(alignment: .leading, spacing: 0) {
                switch module {
                case .changes: ChangeHistory(s: s)
                case .todo: TodoBody(tasks: s.tasks ?? [])
                case .jobs: JobList(jobs: content.jobs, vm: vm)
                // Heavy modules open as screens, never here.
                case .overview, .agents, .files: EmptyView()
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

/// A heavy module's body as the panel's screen.
struct ModuleScreenBody: View {
    let module: InspectorModule
    let s: Snapshot
    let vm: ChatViewModel
    let content: InspectorContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch module {
            case .overview: ContextPanel(s: s, vm: vm) { vm.execute($0) }.id(s.active)
            case .agents: AgentRunList(runs: content.agentRuns)
            case .files: ArtifactsPage(s: s, vm: vm)
            case .changes: ChangeHistory(s: s)
            case .todo: TodoBody(tasks: s.tasks ?? [])
            case .jobs: JobList(jobs: content.jobs, vm: vm)
            }
        }
    }
}

private struct TodoBody: View {
    let tasks: [AgentTask]

    var body: some View {
        if tasks.isEmpty {
            Hint(uiString("no_tasks", table: .inspector))
        } else {
            TaskList(tasks: tasks).padding(.horizontal, 6)
        }
    }
}

/// The agents the chat asked, newest first: the agent, its task, its calls and how it ended.
private struct AgentRunList: View {
    let runs: [AgentRunRow]

    var body: some View {
        if runs.isEmpty {
            Hint(uiString("no_agents", table: .inspector))
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(runs.reversed()) { run in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(run.agent).font(Dusk.text(14, .semibold))
                        Text(run.task)
                            .font(Dusk.text(13))
                            .foregroundStyle(Dusk.secondary)
                            .lineLimit(2)
                        Text([uiPlural("agent_calls", count: run.calls, table: .inspector), outcome(run), duration(run.elapsed)]
                            .joined(separator: " · "))
                            .font(Dusk.text(12))
                            .foregroundStyle(run.outcome == .done ? Dusk.mint : Dusk.warning)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    SheetRule()
                }
            }
        }
    }

    private func outcome(_ run: AgentRunRow) -> String {
        switch run.outcome {
        case .done: uiString("tool_done", table: .activity)
        case .failed: uiString("tool_failed", table: .activity)
        case .stopped: uiString("core_stopped", table: .diagnostics)
        }
    }
}
