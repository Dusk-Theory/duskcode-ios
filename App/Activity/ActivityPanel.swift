// What the agent did in a turn, and the changes of the whole chat.
import DuskCore
import SwiftUI

/// The collapsible group of steps under a question, including the running command.
struct AgentActivity: View {
    let message: Message
    let s: Snapshot
    let console: Console

    @State private var expanded = false
    @State private var visible = 12

    var body: some View {
        let cmd = s.command.flatMap { $0.message == message.id && s.generating == s.active ? $0 : nil }
        let steps = message.actions
        if cmd != nil || !steps.isEmpty {
            let count = steps.count + (cmd == nil ? 0 : 1)
            let edits = steps.reduce(0) { $0 + ($1.report.changes?.files.count ?? 0) }
            let failed = steps.filter { $0.stopped || $0.report.code != 0 }.count
            let shape = RoundedRectangle(cornerRadius: 14)
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 8) {
                        if cmd != nil {
                            ProgressView().controlSize(.small).tint(Dusk.iris).frame(width: 18, height: 18)
                        } else {
                            Glyph("terminal_window", size: 18, color: failed > 0 ? Dusk.amber : Dusk.mint)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(uiString("agent_actions", table: .activity, count)).font(Dusk.text(14, .medium)).foregroundStyle(Dusk.ink)
                            if edits > 0 || failed > 0 {
                                Text(failed > 0 ? uiString("action_summary", table: .activity, edits, failed) : uiString("edit_count", table: .activity, edits))
                                    .font(Dusk.text(12))
                                    .foregroundStyle(failed > 0 ? Dusk.amber : Dusk.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Glyph(expanded ? "caret_down" : "caret_right", size: 16, color: Dusk.secondary)
                    }
                    .padding(12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded {
                    if visible < steps.count {
                        SheetLink(uiString("older_steps", table: .activity, steps.count - visible)) { visible += 12 }
                    }
                    ForEach(max(steps.count - visible, 0)..<steps.count, id: \.self) { index in
                        StepRow(index: index + 1, step: steps[index])
                    }
                }
                if let cmd {
                    let status = console.reviewed?.id == cmd.id ? uiString("review_pending", table: .activity)
                        : console.runningTool ? uiString("running", table: .common) : uiString("waiting_command", table: .activity)
                    Text(uiString("step_position", table: .terminal, cmd.step, cmd.position, cmd.batch))
                        .font(Dusk.text(12))
                        .foregroundStyle(Dusk.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(status).font(Dusk.text(13)).foregroundStyle(Dusk.iris)
                        Text(cmd.text)
                            .font(Dusk.mono(13))
                            .foregroundStyle(Dusk.ink)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(Dusk.panel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Dusk.surface)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Dusk.line, lineWidth: 1))
            .padding(.bottom, 10)
        }
    }
}

/// One finished command: its first line, where it ran and how it ended; opens to the whole
/// command and the saved start of its output. File changes are always listed.
private struct StepRow: View {
    let index: Int
    let step: ActivityStep
    @State private var open = false

    var body: some View {
        let report = step.report
        let status = step.stopped ? uiString("core_stopped", table: .diagnostics) : report.code.map { uiString("exit_code", table: .activity, $0) } ?? uiString("error", table: .common)
        SheetRule()
        VStack(alignment: .leading, spacing: 0) {
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 8) {
                    Glyph(open ? "caret_down" : "caret_right", size: 14, color: Dusk.muted)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(index)  " + (step.command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""))
                            .font(Dusk.mono(13))
                            .foregroundStyle(Dusk.ink)
                            .lineLimit(1)
                        Text(environmentName(step.termux) + " · " + status + " · " + duration(report.elapsed))
                            .font(Dusk.text(12))
                            .foregroundStyle(report.code == 0 && !step.stopped ? Dusk.mint : Dusk.amber)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if !step.path.isEmpty {
                    Text(step.path).font(Dusk.text(13)).foregroundStyle(Dusk.secondary).padding(.bottom, 2)
                }
                Output(step.command)
                if !step.output.isEmpty {
                    BoundedScroll(maxHeight: 220) { Output(step.output) }
                        .padding(.top, 4)
                }
                Spacer().frame(height: 8)
            }
            if let changes = report.changes { ChangesPanel(changes: changes) }
        }
        .padding(.horizontal, 12)
    }
}

/// Page.changes: every change of the chat, newest first.
struct ChangeHistory: View {
    let s: Snapshot

    var body: some View {
        let steps = Array(s.messages.flatMap(\.actions).enumerated().filter { step in
            guard let changes = step.element.report.changes else { return false }
            return !changes.files.isEmpty || changes.partial
        }.reversed())
        Hint(uiString("changes_hint", table: .activity))
        if steps.isEmpty {
            Hint(uiString("no_changes", table: .activity))
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(steps, id: \.offset) { step in
                    StepRow(index: step.offset + 1, step: step.element)
                }
            }
        }
    }
}
