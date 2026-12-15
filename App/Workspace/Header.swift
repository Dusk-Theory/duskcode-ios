import DuskCore
import DuskShell
import SwiftUI

/// The top bar of the chat column: the chat history on the left, the title and status
/// (opening the chat sheet), the context ring, then the new chat button and the ⋯ menu.
struct Header: View {
    let s: Snapshot
    let usage: Usage
    let mode: CommandMode
    let menu: () -> Void
    let show: (Page) -> Void
    let act: (ChatAction) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ActionButton("list", label: uiString("chat_list", table: .chat), action: menu)
                .accessibilityIdentifier("history")
            Button {
                show(.chat)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        if s.temporary { Glyph("cloud", size: 15, color: Dusk.iris) }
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
                .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .duskHover()
            .accessibilityIdentifier("chatMenu")
            ring
            NewChatButton(act: act).equatable()
            ChatMenu(chat: s.active, inProject: s.project != nil, busy: s.generating == s.active,
                     projects: s.projects, act: act).equatable()
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 58)
    }

    /// Permission mode and environment, or how the provider is connected, then the project.
    private var status: String {
        let base = if s.remote, s.settings.terminalTool, mode != .ask {
            uiString(mode.title, table: .terminal) + (s.shell ? " · a-Shell" : " · iOS")
        } else if s.remote {
            uiString("https", table: .chat)
        } else {
            uiString("no_server", table: .chat)
        }
        let kind = s.temporary ? uiString("temporary_chat", table: .chat) + " · " : ""
        return kind + base + (s.project.map { " · " + $0.name } ?? "")
    }

    private var tone: Color {
        switch mode {
        case .ask: Dusk.muted
        case .run: Dusk.amber
        case .bypass: Dusk.red
        }
    }

    /// How full the context window is; opens the context sheet.
    private var ring: some View {
        let limit = s.settings.autoLimit
        let ratio = limit > 0 ? Double(usage.total) / Double(limit) : 0
        let progress = min(1, max(0, ratio))
        let color = ratio >= 0.9 ? Dusk.red : ratio >= 0.7 ? Dusk.amber : Dusk.iris
        let label = limit == 0 ? "—" : ratio < 0.01 && ratio > 0 ? "<1%" : "\(min(100, Int(ratio * 100)))%"
        return Button {
            show(.context)
        } label: {
            ZStack {
                Circle().stroke(Dusk.raised, lineWidth: 2.4)
                if limit > 0 {
                    Circle()
                        .trim(from: 0, to: max(8.0 / 360, progress))
                        .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.2), value: progress)
                }
                Text(label)
                    .font(Dusk.text(11, .medium))
                    .monospacedDigit()
                    .foregroundStyle(Dusk.ink)
            }
            .frame(width: 34, height: 34)
            .frame(width: 48, height: 48)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .duskHover()
        .accessibilityLabel(uiString("context", table: .common))
        .accessibilityValue(label)
    }
}
