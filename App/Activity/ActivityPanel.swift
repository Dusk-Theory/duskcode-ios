// One step of what the agent did, and the changes of the whole chat. The turn as a whole
// is the "Worked for" row (`TurnActivity`).
import DuskCore
import SwiftUI

/// One finished command: its first line, where it ran and how it ended; opens to the whole
/// command and the saved start of its output. File changes are always listed.
struct StepRow: View {
    let index: Int
    let step: ActivityStep
    /// Tools whose output is web content (`Untrusted.wrap`).
    static let untrusted: Set<String> = ["web_fetch", "web_search", "image_search"]
    @Environment(\.zoom) private var zoom
    @State private var open = false

    var body: some View {
        let report = step.report
        let status = step.stopped ? uiString("core_stopped", table: .diagnostics)
            : !step.isTerminal ? uiString(report.code == 0 ? "tool_done" : "tool_failed", table: .activity)
            : report.code.map { uiString("exit_code", table: .activity, $0) } ?? uiString("error", table: .common)
        let place = (step.agent.map { uiString("agent_label", table: .catalog, $0) + " · " } ?? "")
            + (step.isTerminal ? shellName : step.tool ?? "")
        SheetRule()
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.play(.tap)
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Glyph(open ? "caret_down" : "caret_right", size: 14, color: Dusk.muted)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(index)  " + (step.command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""))
                            .font(Dusk.mono(13 * zoom))
                            .foregroundStyle(Dusk.ink)
                            .lineLimit(1)
                        Text(place + " · " + status + " · " + duration(report.elapsed))
                            .font(Dusk.text(12 * zoom))
                            .foregroundStyle(report.code == 0 && !step.stopped ? Dusk.mint : Dusk.warning)
                        // What the model read here came from the internet.
                        if let tool = step.tool, Self.untrusted.contains(tool) { UntrustedLabel().padding(.top, 3) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            if open {
                if !step.path.isEmpty {
                    Text(step.path).font(Dusk.text(13 * zoom)).foregroundStyle(Dusk.secondary).padding(.bottom, 2)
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
