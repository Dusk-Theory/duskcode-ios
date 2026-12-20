// The side panel's Agents: the chat's subagents, after the original's subagents stage
// (clients/desktop/src/columns/inspector/agents): a row per agent under the one that asked
// it, with its state and what it does now, Stop while it works, and its task, steps and
// answer when it unfolds.
import DuskCore
import SwiftUI

struct AgentList: View {
    let agents: [AgentRow]
    let s: Snapshot
    let vm: ChatViewModel

    @State private var activeOnly = false

    var body: some View {
        if agents.isEmpty {
            Hint(uiString("no_agents", table: .inspector))
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                let active = agents.filter { $0.record.status.busy }
                if agents.count > 1 {
                    Picker(uiString("agent_filter", table: .inspector), selection: $activeOnly) {
                        Text(uiString("agent_all", table: .inspector) + " (\(agents.count))").tag(false)
                        Text(uiString("agent_active", table: .inspector) + " (\(active.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 8)
                    if activeOnly && active.isEmpty {
                        Hint(uiString("agent_idle", table: .inspector))
                    }
                }
                ForEach(activeOnly && agents.count > 1 ? active : agents) { row in
                    AgentRowView(row: row, s: s, vm: vm)
                    SheetRule()
                }
            }
        }
    }
}

private struct AgentRowView: View {
    let row: AgentRow
    let s: Snapshot
    let vm: ChatViewModel

    @State private var open = false

    var body: some View {
        let record = row.record
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    Haptics.play(.tap)
                    withMotion(Motion.smooth) { open.toggle() }
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        AgentDot(status: record.status).padding(.top, 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.name + " · " + record.agent)
                                .font(Dusk.text(14, .semibold))
                                .lineLimit(1)
                            Text(state)
                                .font(Dusk.text(12))
                                .foregroundStyle(record.status == .failed ? Dusk.red : Dusk.secondary)
                                .lineLimit(2)
                            Text(row.task)
                                .font(Dusk.text(13))
                                .foregroundStyle(Dusk.muted)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(.row))
                .accessibilityElement(children: .combine)
                if record.status.busy {
                    Button(uiString("stop", table: .common)) {
                        Haptics.play(.tap)
                        vm.stopAgent(record.id)
                    }
                    .font(Dusk.text(13, .medium))
                    .foregroundStyle(Dusk.red)
                    .buttonStyle(.pressable(.button))
                    .accessibilityHint(uiString("agent_stop_hint", table: .inspector))
                }
            }
            if open {
                detail
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Dusk.raised, in: .rounded(.large))
            }
        }
        .padding(.leading, CGFloat(record.depth - 1) * 14)
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 8) {
            let record = row.record
            Text(record.id)
                .font(Dusk.mono(11))
                .foregroundStyle(Dusk.muted)
                .textSelection(.enabled)
            Text(uiString("agent_task", table: .inspector))
                .font(Dusk.text(12, .medium))
                .foregroundStyle(Dusk.secondary)
            Text(record.task)
                .font(Dusk.text(13))
                .textSelection(.enabled)
            let steps = row.steps(in: s.messages)
            if !steps.isEmpty {
                TurnActivity(parts: TurnParts(steps: steps).parts, s: s, vm: vm)
            }
            if !record.answer.isBlank {
                Text(uiString(record.status == .finished ? "agent_answer" : "agent_so_far", table: .inspector))
                    .font(Dusk.text(12, .medium))
                    .foregroundStyle(Dusk.secondary)
                ResponseText(raw: record.answer, s: s, vm: vm)
            }
        }
    }

    /// Its phase and what it does now while it works; else how it ended. Calls and tokens after.
    private var state: String {
        let record = row.record
        var fields: [String]
        switch record.status {
        case .working:
            fields = [phase(record.phase)]
            if let activity = row.activity { fields.append(activity) }
        case .waiting: fields = [uiString("agent_waiting", table: .inspector)]
        case .finished: fields = [uiString("agent_state_finished", table: .inspector)]
        case .failed: fields = [uiString("agent_state_failed", table: .inspector)]
        case .stopped: fields = [uiString("agent_state_stopped", table: .inspector)]
        case .interrupted: fields = [uiString("agent_interrupted", table: .inspector)]
        }
        if record.calls > 0 { fields.append(uiPlural("agent_calls", count: record.calls, table: .inspector)) }
        return fields.joined(separator: " · ")
    }

    private func phase(_ phase: AgentPhase) -> String {
        switch phase {
        case .planning: uiString("agent_planning", table: .inspector)
        case .executing: uiString("agent_executing", table: .inspector)
        case .reviewing: uiString("agent_reviewing", table: .inspector)
        case .done: uiString("agent_wrapping_up", table: .inspector)
        case .paused: uiString("agent_paused", table: .inspector)
        }
    }
}

/// The job dot's colours for an agent: the accent breathing while it works, green when it
/// finished, red when it failed, grey otherwise.
private struct AgentDot: View {
    let status: AgentStatus

    var body: some View {
        JobDot(status: jobStatus).id(status)
    }

    private var jobStatus: JobStatus {
        switch status {
        case .working, .waiting: .running
        case .finished: .completed
        case .failed: .failed
        case .stopped: .cancelled
        case .interrupted: .interrupted
        }
    }
}
