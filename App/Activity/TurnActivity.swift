// The "Worked for …" row above an answer: a summary for the whole turn (time, steps,
// tokens, the files it changed), opening to every step. While the turn runs it ticks and
// shows the step in flight.
import DuskCore
import SwiftUI

/// The step the running turn waits on, as the activity row shows it.
struct LiveStep {
    let command: Command
    let status: String
}

struct TurnActivity: View {
    let steps: [ActivityStep]
    /// Milliseconds the finished turn took; nil for old rows and while running.
    var elapsed: Int64?
    /// The answer's detail tag, for its token count and the line under the row.
    var detail = ""
    /// Set while the turn runs: when it started, its tool tokens and the step in flight.
    var started: Date?
    var liveTokens = 0
    var current: LiveStep?

    @Environment(\.zoom) private var zoom
    @State private var open = false
    @State private var visible = 12

    private var running: Bool { started != nil }
    private var files: [FileDiff] { steps.compactMap(\.report.changes).flatMap(\.files) }

    var body: some View {
        let files = files
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.play(.tap)
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                header
            }
            .buttonStyle(.pressable(.row))
            .duskHover()
            .accessibilityIdentifier("workedFor")
            if !open, !files.isEmpty { FileChips(files: files) }
            if let current, !open { LiveCommand(step: current) }
            if open { details }
        }
        .padding(.bottom, 6)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if running {
                ProgressView().controlSize(.small).tint(Dusk.iris)
                    .frame(width: 26, height: 26)
            } else {
                DuskCube(size: 26)
            }
            TimelineView(.periodic(from: .now, by: running ? 1 : 3600)) { context in
                let title = title(at: context.date)
                Text(title)
                    .font(Dusk.text(13 * zoom, .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .motion(Motion.snappy, value: title)
                    .foregroundStyle(running ? Dusk.iris : Dusk.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Glyph("caret_right", size: 13 * zoom, color: Dusk.muted)
                .rotationEffect(.degrees(open ? 90 : 0))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func title(at now: Date) -> String {
        var parts: [String] = []
        if let started {
            parts.append(uiString("working_for", table: .activity, duration(Int64(max(0, now.timeIntervalSince(started)) * 1000))))
        } else if let elapsed {
            parts.append(uiString("worked_for", table: .activity, duration(elapsed)))
        } else {
            parts.append(uiString("worked", table: .activity))
        }
        let count = steps.count + (current == nil ? 0 : 1)
        if count > 0 { parts.append(uiPlural("step_count", count: count, table: .activity)) }
        if let tokens = running ? (liveTokens > 0 ? liveTokens : nil) : answerTokens(detail) {
            parts.append(uiString("token_count", table: .activity, shortCount(tokens)))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var details: some View {
        let shown = max(steps.count - visible, 0)..<steps.count
        VStack(alignment: .leading, spacing: 0) {
            if !detail.isEmpty {
                Text(messageDetail(detail))
                    .font(Dusk.text(13 * zoom))
                    .foregroundStyle(Dusk.muted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            if !shown.isEmpty, shown.lowerBound > 0 {
                SheetLink(uiString("older_steps", table: .activity, shown.lowerBound)) { visible += 12 }
            }
            ForEach(shown, id: \.self) { index in
                StepRow(index: index + 1, step: steps[index])
            }
            if let current { LiveCommand(step: current).padding(.horizontal, 12).padding(.bottom, 8) }
            if steps.count + (current == nil ? 0 : 1) > 3 {
                SheetRule()
                Button {
                    Haptics.play(.tap)
                    withMotion(Motion.smooth) { open = false }
                } label: {
                    HStack(spacing: 6) {
                        Glyph("caret_down", size: 13, color: Dusk.muted).rotationEffect(.degrees(180))
                        Text(uiString("fold", table: .activity)).font(Dusk.text(13 * zoom, .medium))
                    }
                    .foregroundStyle(Dusk.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(.row))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Dusk.surface)
        .clipShape(.rounded(.large))
        .overlay(RoundedRectangle.rounded(.large).strokeBorder(Dusk.line, lineWidth: 1))
        .entrance(.rise)
    }
}

/// The files a folded turn changed, so they stay in sight: up to three, then a count.
private struct FileChips: View {
    let files: [FileDiff]

    @Environment(\.zoom) private var zoom

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
        .padding(.bottom, 6)
    }

    @ViewBuilder private var chips: some View {
        let shown = files.prefix(3)
        ForEach(Array(shown.enumerated()), id: \.offset) { _, file in
            HStack(spacing: 4) {
                Text((file.path as NSString).lastPathComponent)
                    .font(Dusk.mono(12 * zoom))
                    .foregroundStyle(Dusk.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("+\(file.added)").font(Dusk.text(11 * zoom)).foregroundStyle(Dusk.mint)
                Text("−\(file.removed)").font(Dusk.text(11 * zoom)).foregroundStyle(Dusk.red)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Dusk.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Dusk.line, lineWidth: 1))
        }
        if files.count > shown.count {
            Text("+\(files.count - shown.count)").font(Dusk.text(12 * zoom)).foregroundStyle(Dusk.muted)
        }
    }
}

/// The command the turn waits on: its status and first lines.
private struct LiveCommand: View {
    let step: LiveStep

    @Environment(\.zoom) private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(step.status).font(Dusk.text(13 * zoom, .medium)).foregroundStyle(Dusk.iris)
                Text((step.command.agent.map { uiString("agent_label", table: .catalog, $0) + " · " } ?? "")
                     + uiString("step_position", table: .terminal, step.command.step, step.command.position, step.command.batch))
                    .font(Dusk.text(12 * zoom))
                    .foregroundStyle(Dusk.secondary)
            }
            Text(step.command.text)
                .font(Dusk.mono(13 * zoom))
                .foregroundStyle(Dusk.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Dusk.panel, in: .rounded(.medium))
        .overlay(RoundedRectangle.rounded(.medium).strokeBorder(Dusk.line, lineWidth: 1))
        .padding(.bottom, 4)
    }
}

/// Tokens of an answer from its detail tag: the reported output of `dusk.meter`, else the
/// counted tokens of `dusk.stats`.
func answerTokens(_ detail: String) -> Int? {
    let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
    if detail.hasPrefix("dusk.meter:"), parts.count == 4 { return Int(parts[2]) }
    if detail.hasPrefix("dusk.stats:"), parts.count == 4 { return Int(parts[2]) }
    return nil
}

/// 950, 12.3k, 1.2M.
func shortCount(_ value: Int) -> String {
    switch value {
    case ..<1_000: "\(value)"
    case ..<1_000_000: String(format: "%.1fk", Double(value) / 1_000).replacingOccurrences(of: ".0k", with: "k")
    default: String(format: "%.1fM", Double(value) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
    }
}
