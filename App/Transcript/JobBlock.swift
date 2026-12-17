// A finished background job in the transcript, as the original shows its message: the job's
// name and how it ended, with a terminal icon (an alert one when it did not complete), and
// its result when it unfolds.
import DuskCore
import SwiftUI

struct JobBlock: View {
    let result: JobResult

    @Environment(\.zoom) private var zoom
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.play(.tap)
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    if result.failed {
                        Glyph(symbol: "exclamationmark.circle", size: 15, color: Dusk.red)
                    } else {
                        Glyph("terminal_window", size: 15, color: Dusk.secondary)
                    }
                    Text(title)
                        .font(Dusk.text(14 * zoom, .medium))
                        .foregroundStyle(Dusk.ink)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Glyph(open ? "caret_down" : "caret_right", size: 14, color: Dusk.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            if open, !result.output.isEmpty {
                BoundedScroll(maxHeight: 260) { Output(result.output) }
            }
        }
        .padding(12)
        .background(Dusk.panel, in: .rounded(.medium))
        .overlay(RoundedRectangle.rounded(.medium).strokeBorder(Dusk.line, lineWidth: 1))
        .padding(.vertical, 6)
    }

    /// "name: status", the status in words (the original's `JobResult::title`).
    private var title: String {
        guard !result.status.isEmpty else { return uiString("job_result", table: .activity) }
        return result.name + ": " + result.status.replacingOccurrences(of: "_", with: " ")
    }
}
