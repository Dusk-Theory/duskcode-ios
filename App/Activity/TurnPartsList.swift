// The parts of a turn in order: the notes the model wrote between its calls and the groups
// of steps they lead, each group under a heading that says what its latest call does.
// The heading of a running group swaps as its calls go by; a finished one keeps its last.
import DuskCore
import SwiftUI

struct TurnPartsList: View {
    let parts: [TurnPart]
    let s: Snapshot
    let vm: ChatViewModel
    /// The call in flight; it belongs to the last group.
    var current: LiveStep?

    var body: some View {
        let last = parts.lastIndex { if case .steps = $0 { true } else { false } }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                switch part {
                case let .note(text):
                    ResponseText(raw: text, s: s, vm: vm)
                        .padding(.vertical, 6)
                case let .steps(steps):
                    StepGroup(steps: steps, first: first(of: index), current: index == last ? current : nil)
                }
            }
        }
    }

    /// The number of the first step of the group at `index`, counting through the turn.
    private func first(of index: Int) -> Int {
        parts[..<index].reduce(1) { count, part in
            if case let .steps(steps) = part { return count + steps.count }
            return count
        }
    }
}

/// A group of steps under its heading; opens to the steps themselves.
private struct StepGroup: View {
    let steps: [ActivityStep]
    let first: Int
    var current: LiveStep?

    @Environment(\.zoom) private var zoom
    @State private var open = false

    var body: some View {
        let count = steps.count + (current == nil ? 0 : 1)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.play(.tap)
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Glyph("caret_right", size: 13 * zoom, color: Dusk.muted)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    SwapText(TurnParts.title(steps, current: current?.command).map(stepTitle) ?? "") { title in
                        Text(title)
                            .font(Dusk.text(14 * zoom, .medium))
                            .foregroundStyle(Dusk.secondary)
                    }
                    if count > 1 {
                        Text(uiPlural("step_count", count: count, table: .activity))
                            .font(Dusk.text(12 * zoom))
                            .foregroundStyle(Dusk.muted)
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            .accessibilityIdentifier("stepGroup")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { offset, step in
                        StepRow(index: first + offset, step: step)
                    }
                }
                .entrance(.rise)
            }
        }
    }
}

/// The words of a heading or of the live row.
func stepTitle(_ title: StepTitle) -> String {
    switch title {
    case let .described(text): text
    case let .phrase(key): uiString(key, table: .activity)
    }
}
