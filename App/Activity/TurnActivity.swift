// The "Worked for …" row above an answer: the whole turn folded into one line (time and
// tokens, the files it changed), opening to the notes and groups of steps in the order
// they came. While the answer of a running turn is written the row ticks.
import DuskCore
import SwiftUI

/// The call the running turn waits on or runs, as the activity rows show it.
struct LiveStep {
    let command: Command
    let status: String
}

struct TurnActivity: View {
    let parts: [TurnPart]
    let s: Snapshot
    let vm: ChatViewModel
    /// Milliseconds the finished turn took; nil for old rows and while running.
    var elapsed: Int64?
    /// The answer's detail tag, for its token count and the line under the row.
    var detail = ""
    /// Set while the turn runs: when it started, the tokens it used and the call in flight.
    var started: Date?
    var spent: Int?
    var current: LiveStep?

    @Environment(\.zoom) private var zoom
    @State private var open = false

    private var running: Bool { started != nil }
    private var steps: [ActivityStep] {
        parts.flatMap { part -> [ActivityStep] in
            if case let .steps(steps) = part { return steps }
            return []
        }
    }

    var body: some View {
        let files = steps.compactMap(\.report.changes).flatMap(\.files)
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
            if let current, !open {
                LiveCommand(step: current, toBackground: vm.canSendToBackground(current.command)
                    ? { vm.sendToBackground(current.command) } : nil)
            }
            if open { details }
        }
        .padding(.bottom, 6)
    }

    private var header: some View {
        HStack(spacing: 6) {
            TimelineView(.periodic(from: .now, by: running ? 1 : 3600)) { context in
                Text(title(at: context.date))
                    .font(Dusk.text(13 * zoom, .medium))
                    .monospacedDigit()
                    .foregroundStyle(Dusk.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Glyph("caret_right", size: 13 * zoom, color: Dusk.muted)
                .rotationEffect(.degrees(open ? 90 : 0))
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func title(at now: Date) -> String {
        var parts: [String] = []
        if let started {
            parts.append(uiString("worked_for", table: .activity, clock(Int64(max(0, now.timeIntervalSince(started)) * 1000))))
        } else if let elapsed {
            parts.append(uiString("worked_for", table: .activity, clock(elapsed)))
        } else {
            parts.append(uiString("worked", table: .activity))
            if !steps.isEmpty { parts.append(uiPlural("step_count", count: steps.count, table: .activity)) }
        }
        if let tokens = running ? spent : answerTokens(detail) {
            parts.append(uiString("token_count", table: .activity, shortCount(tokens)))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !detail.isEmpty {
                Text(messageDetail(detail))
                    .font(Dusk.text(13 * zoom))
                    .foregroundStyle(Dusk.muted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            TurnPartsList(parts: parts, s: s, vm: vm, current: current)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            if parts.count > 3 {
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
struct LiveCommand: View {
    let step: LiveStep
    /// Sends the running command to the background; nil when it cannot go.
    var toBackground: (() -> Void)?

    @Environment(\.zoom) private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(step.status).font(Dusk.text(13 * zoom, .medium)).foregroundStyle(Dusk.iris)
                Text((step.command.agent.map { uiString("agent_label", table: .catalog, $0) + " · " } ?? "")
                     + uiString("step_position", table: .terminal, step.command.step, step.command.position, step.command.batch))
                    .font(Dusk.text(12 * zoom))
                    .foregroundStyle(Dusk.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let toBackground {
                    Button(uiString("to_background", table: .activity)) {
                        Haptics.play(.tap)
                        toBackground()
                    }
                    .font(Dusk.text(12 * zoom, .medium))
                    .foregroundStyle(Dusk.accent)
                    .buttonStyle(.pressable(.button))
                    .accessibilityHint(uiString("to_background_hint", table: .activity))
                }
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

/// Tokens of an answer from its detail tag: what the turn used by the server's report
/// (`dusk.meter`, input and output), else the counted tokens of `dusk.stats`.
func answerTokens(_ detail: String) -> Int? {
    let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
    if detail.hasPrefix("dusk.meter:"), parts.count == 4, let input = Int(parts[1]), let output = Int(parts[2]) {
        let (sum, overflow) = input.addingReportingOverflow(output)
        return overflow ? .max : sum
    }
    if detail.hasPrefix("dusk.stats:"), parts.count == 4 { return Int(parts[2]) }
    return nil
}

/// 950, 12.3k, 223.4k, 10.6M.
func shortCount(_ value: Int) -> String {
    switch value {
    case ..<1_000: "\(value)"
    case ..<1_000_000: String(format: "%.1fk", Double(value) / 1_000).replacingOccurrences(of: ".0k", with: "k")
    default: String(format: "%.1fM", Double(value) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
    }
}

/// "9s", "3m 04s", "1h 05m": the part after the first keeps two digits, so the text is as
/// wide at every second of a minute and what follows it does not step sideways.
func clock(_ ms: Int64) -> String {
    let seconds = max(0, ms) / 1000
    let padded = { (value: Int64) in value < 10 ? "0\(value)" : "\(value)" }
    if seconds < 60 { return uiString("clock_seconds", table: .activity, "\(seconds)") }
    if seconds < 3600 { return uiString("clock_minutes", table: .activity, "\(seconds / 60)", padded(seconds % 60)) }
    return uiString("clock_hours", table: .activity, "\(seconds / 3600)", padded(seconds / 60 % 60))
}
