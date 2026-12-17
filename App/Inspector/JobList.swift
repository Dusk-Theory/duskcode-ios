// The side panel's Jobs: the chat's background commands, after the original's jobs column
// (clients/desktop/src/columns/inspector/jobs): a row per job with its state, Stop while it
// runs, and the command and its output when it unfolds.
import DuskCore
import SwiftUI

struct JobList: View {
    let jobs: [JobRecord]
    let vm: ChatViewModel

    var body: some View {
        if jobs.isEmpty {
            Hint(uiString("no_jobs", table: .inspector))
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(jobs.reversed()) { JobRow(job: $0, vm: vm) }
            }
        }
    }
}

private struct JobRow: View {
    let job: JobRecord
    let vm: ChatViewModel

    @State private var open = false
    /// The most lines the unfolded output shows, from its end.
    private static let lines = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    Haptics.play(.tap)
                    withMotion(Motion.smooth) { open.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        JobDot(status: job.status)
                        Text(job.name)
                            .font(Dusk.text(14))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(state)
                                .font(Dusk.text(12))
                                .foregroundStyle(Dusk.secondary)
                                .monospacedDigit()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(.row))
                .accessibilityElement(children: .combine)
                if job.running {
                    Button(uiString("stop", table: .common)) {
                        Haptics.play(.tap)
                        vm.cancelJob(job.id)
                    }
                    .font(Dusk.text(13, .medium))
                    .foregroundStyle(Dusk.red)
                    .buttonStyle(.pressable(.button))
                    .accessibilityHint(uiString("job_stop_hint", table: .inspector))
                }
            }
            if open {
                Text(uiString("job_command", table: .inspector))
                    .font(Dusk.text(12, .medium))
                    .foregroundStyle(Dusk.secondary)
                Output(job.command)
                if job.running {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in output }
                } else {
                    output
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var output: some View {
        let text = vm.engine.jobOutput(chat: job.chat, id: job.id) ?? ""
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        let printed = !text.isEmpty && text != "stdout:\n\nstderr:\n"
        if printed {
            Text(all.count > Self.lines ? uiString("job_output_tail", table: .inspector, Self.lines, all.count)
                 : uiString(job.running ? "job_output_so_far" : "job_output", table: .inspector))
                .font(Dusk.text(12, .medium))
                .foregroundStyle(Dusk.secondary)
            Output(all.suffix(Self.lines).joined(separator: "\n"))
        } else {
            Text(uiString("job_printed_nothing", table: .inspector))
                .font(Dusk.text(12))
                .foregroundStyle(Dusk.muted)
        }
    }

    /// How long it ran while it runs or after it completed; else how it ended.
    private var state: String {
        switch job.status {
        case .running:
            duration(Int64(Date().timeIntervalSince1970 * 1000) - job.started)
        case .completed:
            duration((job.finished ?? job.started) - job.started)
        case .failed: uiString("job_failed", table: .inspector)
        case .cancelled: uiString("job_cancelled", table: .inspector)
        case .timedOut: uiString("job_timed_out", table: .inspector)
        case .interrupted: uiString("job_interrupted", table: .inspector)
        }
    }
}

/// The original's dot: green when it completed, red when it failed or ran out of time, the
/// accent breathing while it runs, grey otherwise.
struct JobDot: View {
    let status: JobStatus

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .opacity(status == .running && dim ? 0.35 : 1)
            .onAppear {
                guard status == .running, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { dim = true }
            }
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch status {
        case .completed: Dusk.mint
        case .failed, .timedOut: Dusk.red
        case .running: Dusk.accent
        case .cancelled, .interrupted: Dusk.muted
        }
    }
}
