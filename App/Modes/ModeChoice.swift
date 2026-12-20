// The chat's mode on screen: its words and icon, the choice of the mode at the top of the
// mode and access sheet (opened from the access chip), and the small label on the composer
// card while the chat is not in Main. Choosing a mode sets the chat's policy; what a mode
// allows is decided in the core (`ChatMode`, `ToolGate`).
import DuskCore
import SwiftUI

extension ChatMode {
    var title: String {
        switch self {
        case .main: uiString("mode_main", table: .modes)
        case .plan: uiString("mode_plan", table: .modes)
        case .team: uiString("mode_team", table: .modes)
        case .orchestrator: uiString("mode_orchestrator", table: .modes)
        }
    }

    /// One line on what the mode does.
    var hint: String {
        switch self {
        case .main: uiString("mode_main_hint", table: .modes)
        case .plan: uiString("mode_plan_hint", table: .modes)
        case .team: uiString("mode_team_hint", table: .modes)
        case .orchestrator: uiString("mode_orchestrator_hint", table: .modes)
        }
    }

    /// The tools the mode keeps, in a sentence.
    var toolsHint: String {
        switch self {
        case .main: uiString("mode_main_tools", table: .modes)
        case .plan: uiString("mode_plan_tools", table: .modes)
        case .team: uiString("mode_team_tools", table: .modes)
        case .orchestrator: uiString("mode_orchestrator_tools", table: .modes)
        }
    }

    var icon: String {
        switch self {
        case .main: "pencil"
        case .plan: "list"
        case .team: "list"
        case .orchestrator: "fork"
        }
    }
}

extension Snapshot {
    /// The mode the active chat runs in.
    var mode: ChatMode { policy.effectiveMode(default: settings.mode) }
}

/// The modes as options; the chosen one is the chat's (`mode`), and choosing pins it.
struct ModeOptions: View {
    let s: Snapshot
    let vm: ChatViewModel
    let done: () -> Void

    var body: some View {
        SheetSection(uiString("mode_section", table: .modes))
        ForEach(ChatMode.allCases) { mode in
            SheetOption(icon: mode.icon, title: mode.title, selected: s.mode == mode, hint: mode.hint) { choose(mode) }
                .accessibilityIdentifier("mode_" + mode.rawValue)
        }
        Hint(uiString("mode_scope", table: .modes))
    }

    private func choose(_ mode: ChatMode) {
        guard mode != s.mode || s.policy.chatMode == nil else { return done() }
        var policy = s.policy
        policy.chatMode = mode
        vm.execute(.context(chat: s.active, policy: policy), success: done)
    }
}

/// The chat's mode on top of the composer card while it is not Main; a tap opens the sheet.
struct ModeTag: View {
    let mode: ChatMode
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.tap)
            action()
        } label: {
            HStack(spacing: 4) {
                Glyph(mode.icon, size: 12, color: Dusk.amber)
                Text(mode.title).font(Dusk.text(12, .medium)).foregroundStyle(Dusk.amber)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Dusk.amber.opacity(0.12), in: .rounded(.small))
            .contentShape(.rounded(.small))
        }
        .buttonStyle(.pressable())
        .accessibilityLabel(uiString("mode_label", table: .modes, mode.title))
        .accessibilityIdentifier("modeTag")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 0, trailing: 10))
    }
}
