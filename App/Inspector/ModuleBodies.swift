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
            case .agents: AgentList(agents: content.agents, s: s, vm: vm)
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
