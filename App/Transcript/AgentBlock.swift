// A subagent's message in the transcript, as the original shows mail from an agent: who
// wrote and how it ended (finished, failed, stopped) or that it wrote mid-task, and the
// words when it unfolds.
import DuskCore
import SwiftUI

struct AgentBlock: View {
    let letter: AgentLetter.Read
    let s: Snapshot
    let vm: ChatViewModel

    @Environment(\.zoom) private var zoom
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.play(.tap)
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    if letter.kind == .failed {
                        Glyph(symbol: "exclamationmark.circle", size: 15, color: Dusk.red)
                    } else {
                        Glyph("fork", size: 15, color: Dusk.secondary)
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
            if open, !letter.body.isBlank {
                ResponseText(raw: letter.body, s: s, vm: vm)
            }
        }
        .padding(12)
        .background(Dusk.panel, in: .rounded(.medium))
        .overlay(RoundedRectangle.rounded(.medium).strokeBorder(Dusk.line, lineWidth: 1))
        .padding(.vertical, 6)
    }

    private var title: String {
        let name = letter.name.isEmpty ? uiString("agent_someone", table: .activity) : letter.name
        return switch letter.kind {
        case .finished: uiString("agent_finished", table: .activity, name)
        case .failed: uiString("agent_failed_message", table: .activity, name)
        case .stopped: uiString("agent_stopped", table: .activity, name)
        case .message: uiString("agent_wrote", table: .activity, name)
        }
    }
}
