// One chat in the history: tap to open; long press (or right click) and swipe for Rename,
// Pin, Move to project and Delete. The actions work on any chat, not only the active one.
import DuskCore
import SwiftUI

/// What a row asks the history for.
enum RowAction {
    case open(Chat)
    case rename(Chat)
    case pin(Chat)
    case move(Chat, project: Int64?)
    case delete(Chat)
}

struct ChatRow: View {
    let chat: Chat
    let selected: Bool
    let generating: Bool
    /// The project to name under the title (pinned chats), if any.
    let project: String?
    let projects: [Project]
    let act: (RowAction) -> Void

    @State private var hovered = false

    private var title: String {
        chat.title.isBlank ? uiString("new_chat", table: .chat) : chat.title
    }

    private var hint: String? {
        generating ? uiString("generating", table: .chat) : project
    }

    var body: some View {
        Button { act(.open(chat)) } label: {
            HStack(spacing: 10) {
                if chat.temporary { Glyph("temporary", size: 17, color: Dusk.iris) }
                if chat.pinned && !chat.temporary { Glyph("pin", size: 15, color: Dusk.muted) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(Dusk.text(16))
                        .foregroundStyle(selected ? Dusk.amber : Dusk.ink)
                        .lineLimit(1)
                    if let hint {
                        Text(hint).font(Dusk.text(13)).foregroundStyle(generating ? Dusk.iris : Dusk.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(selected ? Dusk.amber.opacity(0.12) : hovered ? Dusk.ink.opacity(0.05) : .clear,
                        in: .rounded(.medium))
            .contentShape(.rounded(.medium))
            .motion(Motion.snappy, value: selected)
        }
        .buttonStyle(.pressable(.row))
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { actions }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { act(.delete(chat)) } label: {
                Label(uiString("delete", table: .common), image: "trash")
            }
            Button { act(.rename(chat)) } label: { Label(uiString("rename", table: .chat), image: "pencil") }
                .tint(Dusk.raised)
        }
        .swipeActions(edge: .leading) {
            if !chat.temporary {
                Button { act(.pin(chat)) } label: { Label(pinTitle, image: "pin") }
                    .tint(Dusk.iris)
            }
        }
    }

    private var pinTitle: String {
        uiString(chat.pinned ? "unpin_chat" : "pin_chat", table: .chat)
    }

    @ViewBuilder private var actions: some View {
        Button { act(.rename(chat)) } label: { Label(uiString("rename", table: .chat), image: "pencil") }
        if !chat.temporary {
            Button { act(.pin(chat)) } label: { Label(pinTitle, image: "pin") }
        }
        Menu {
            Button { act(.move(chat, project: nil)) } label: {
                Label(uiString("no_project", table: .projects), image: chat.project == nil ? "check" : "terminal_window")
            }
            ForEach(projects) { project in
                Button { act(.move(chat, project: project.id)) } label: {
                    Label(project.name, image: chat.project == project.id ? "check" : "folder")
                }
            }
        } label: {
            Label(uiString("move_to_project", table: .chat), image: "folder")
        }
        .disabled(generating)
        Divider()
        Button(role: .destructive) { act(.delete(chat)) } label: {
            Label(uiString("delete", table: .common), image: "trash")
        }
    }
}

/// A project in the history: its name folds its chats; + starts a chat in it, the dashed bubble a
/// temporary one, ⋯ edits or forgets it.
struct ProjectRow: View {
    let project: Project
    let folded: Bool
    /// A temporary chat of this project is open: its bubble is filled.
    var temporaryOpen = false
    let fold: () -> Void
    let start: (_ temporary: Bool) -> Void
    let edit: () -> Void
    let forget: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: fold) {
                HStack(spacing: 8) {
                    Glyph(folded ? "caret_right" : "caret_down", size: 13, color: Dusk.muted)
                    Glyph("folder", size: 19, color: Dusk.secondary)
                    Text(project.name)
                        .font(Dusk.text(15, .medium))
                        .foregroundStyle(Dusk.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            .accessibilityValue(uiString(folded ? "folded" : "unfolded", table: .chat))
            ActionButton("plus", label: uiString("new_chat_in", table: .chat, project.name), tint: Dusk.secondary) { start(false) }
            ActionButton(temporaryOpen ? "temporary_fill" : "temporary", label: uiString("new_temporary_chat_in", table: .chat, project.name), tint: Dusk.secondary) {
                start(true)
            }
            Menu {
                Button { start(false) } label: { Label(uiString("new_chat", table: .chat), image: "plus") }
                Button { start(true) } label: { Label(uiString("new_temporary_chat", table: .chat), image: "temporary") }
                Button(action: edit) { Label(uiString("edit_project", table: .projects), image: "pencil") }
                Divider()
                Button(role: .destructive, action: forget) {
                    Label(uiString("forget_project", table: .projects), image: "trash")
                }
            } label: {
                Glyph("dots_three", size: 21, color: Dusk.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.pressable(.icon))
            .accessibilityLabel(uiString("project_actions", table: .chat, project.name))
        }
    }
}
