import DuskCore
import DuskShell
import SwiftUI

/// The top bar of the chat column: the chat history on the left, the title and status
/// (opening the chat sheet), then the new chat button, the ⋯ menu and the side panel. The
/// context ring and the message history live in the composer.
struct Header: View {
    let s: Snapshot
    let mode: CommandMode
    let menu: () -> Void
    /// Show or hide the side panel (`Inspector`).
    let panel: () -> Void
    let show: (Page) -> Void
    let act: (ChatAction) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ActionButton("list", label: uiString("chat_list", table: .chat), action: menu)
                .accessibilityIdentifier("history")
            Button {
                Haptics.play(.tap)
                show(.chat)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        if s.temporary { Glyph("temporary_fill", size: 15, color: Dusk.iris) }
                        Text(s.title)
                            .font(Dusk.text(16, .semibold))
                            .foregroundStyle(Dusk.ink)
                            .lineLimit(1)
                        Glyph("caret_down", size: 13, color: Dusk.muted)
                    }
                    Text(status)
                        .font(Dusk.text(12))
                        .foregroundStyle(tone)
                        .lineLimit(1)
                }
                .padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rounded(.medium))
            }
            .buttonStyle(.pressable(.row))
            .duskHover()
            .accessibilityIdentifier("chatMenu")
            NewChatButton(act: act).equatable()
            ChatMenu(chat: s.active, inProject: s.project != nil, busy: s.generating == s.active,
                     projects: s.projects, act: act).equatable()
            ActionButton("sidebar_right", label: uiString("side_panel", table: .inspector), action: panel)
                .accessibilityIdentifier("sidePanel")
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 58)
    }

    /// Permission mode, or how the provider is connected, then the project.
    private var status: String {
        let base = if s.remote, s.settings.terminalTool, mode != .ask {
            uiString(mode.title, table: .terminal)
        } else if s.remote {
            uiString(URLComponents(string: s.settings.endpoint)?.scheme?.lowercased() == "http" ? "http" : "https", table: .chat)
        } else {
            uiString("no_server", table: .chat)
        }
        let kind = s.temporary ? uiString("temporary_chat", table: .chat) + " · " : ""
        return kind + base + (s.project.map { " · " + $0.name } ?? "")
    }

    private var tone: Color {
        switch mode {
        case .ask: Dusk.muted
        case .run: Dusk.warning
        case .bypass: Dusk.red
        }
    }
}
