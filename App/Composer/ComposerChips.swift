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
        Chip(icon: "terminal_window", label: uiString(mode.title, table: .terminal), tint: tone) { show(.permissions) }
            .accessibilityIdentifier("accessChip")
    }
}

/// The chat's model and reasoning effort, under the card on the right.
struct ModelChip: View {
    let s: Snapshot
    let show: (Page) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Chip(icon: "cpu", label: s.model, tint: Dusk.secondary) { show(s.remote ? .model : .provider) }
            if s.remote {
                Chip(icon: "gauge", label: effortTitle(s.effort), tint: Dusk.secondary) { show(.effort) }
            }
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Glyph(icon, size: 15, color: tint)
                Text(label)
                    .font(Dusk.text(13))
                    .foregroundStyle(tint == Dusk.secondary ? Dusk.ink : tint)
                    .lineLimit(1)
                Glyph("caret_down", size: 11, color: Dusk.muted)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .contentShape(Capsule())
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .duskHover()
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
