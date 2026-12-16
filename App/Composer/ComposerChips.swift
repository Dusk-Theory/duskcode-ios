// The chips around the composer card: the chat's access mode, its model and effort, and
// its project. Each shows this chat's own choice (or the default it follows) and opens
// the sheet that changes it.
import DuskCore
import DuskShell
import SwiftUI

/// The access mode of the chat's commands, in the card's bottom row.
struct AccessChip: View {
    let s: Snapshot
    let vm: ChatViewModel
    let show: (Page) -> Void

    var body: some View {
        let mode = vm.commands.mode(for: s)
        let tone: Color = switch mode {
        case .ask: Dusk.secondary
        case .run: Dusk.warning
        case .bypass: Dusk.red
        }
        Chip(icon: "terminal_window", label: uiString(mode.title, table: .terminal), tint: tone, compact: true) {
            show(.permissions)
        }
        .accessibilityIdentifier("accessChip")
    }
}

/// The chat's model under the card on the right; its sheet also sets the reasoning effort.
struct ModelChip: View {
    let s: Snapshot
    let show: (Page) -> Void

    var body: some View {
        Chip(icon: "cpu", label: s.model, tint: s.remote ? Dusk.secondary : Dusk.accent) {
            show(s.remote ? .model : .provider)
        }
        .accessibilityIdentifier("modelChip")
    }
}

/// The chat's project under the card on the left; opens the projects.
struct ProjectChip: View {
    let s: Snapshot
    let show: (Page) -> Void

    var body: some View {
        Chip(icon: "folder", label: s.project?.name ?? uiString("no_project", table: .projects), tint: Dusk.secondary) {
            show(.projects)
        }
        .accessibilityIdentifier("projectChip")
    }
}

/// A small control: icon, label, caret.
struct Chip: View {
    let icon: String
    let label: String
    var tint: Color = Dusk.secondary
    var compact = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.tap)
            action()
        } label: {
            Group {
                if compact {
                    // History, Stop and Send can all be present on a narrow phone.
                    ViewThatFits(in: .horizontal) {
                        row
                        HStack(spacing: 3) {
                            title.lineLimit(2).frame(width: 96)
                            Glyph("caret_down", size: 11, color: Dusk.muted)
                        }
                        HStack(spacing: 3) {
                            Glyph(icon, size: 18, color: tint)
                            Glyph("caret_down", size: 11, color: Dusk.muted)
                        }
                        .frame(width: 44)
                    }
                } else {
                    row
                }
            }
            .frame(minHeight: 44)
            .contentShape(Capsule())
            .motion(Motion.snappy, value: label)
        }
        .buttonStyle(.pressable())
        .duskHover()
        .accessibilityLabel(label)
    }

    private var title: some View {
        Text(label)
            .font(Dusk.text(13, .medium))
            .foregroundStyle(tint)
            .multilineTextAlignment(.leading)
            .minimumScaleFactor(0.9)
    }

    private var row: some View {
        HStack(spacing: 4) {
            Glyph(icon, size: 15, color: tint)
            title.lineLimit(1)
            Glyph("caret_down", size: 11, color: Dusk.muted)
        }
        .padding(.horizontal, 8)
    }
}

/// The name of a reasoning effort from `Settings.efforts`; an unknown value as it is.
func effortTitle(_ effort: String) -> String {
    switch effort {
    case "default": uiString("effort_default", table: .settings)
    case "off": uiString("effort_off", table: .settings)
    case "minimal": uiString("effort_minimal", table: .settings)
    case "low": uiString("effort_low", table: .composer)
    case "medium": uiString("effort_medium", table: .composer)
    case "high": uiString("effort_high", table: .composer)
    case "xhigh": uiString("effort_xhigh", table: .composer)
    case "max": uiString("effort_max", table: .composer)
    default: effort
    }
}
