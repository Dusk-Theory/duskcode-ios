// The right end of the chat's top bar: the new chat button and the ⋯ menu of the chat.
// Both are Equatable views over the few values they show, so streamed text does not
// rebuild an open menu.
import DuskCore
import SwiftUI

/// What the top bar's buttons ask for.
enum ChatAction {
    case new
    case temporary
    case rename
    case search
    case artifacts
    case attach(Int64)
    case newProject
    case delete

    /// The press: a new chat is a tap, a pick from the menu a selection, moving the chat
    /// into a project a success. Delete only asks here; its confirmation feels destructive.
    var haptic: Haptic {
        switch self {
        case .new, .temporary: .tap
        case .rename, .search, .artifacts, .newProject, .delete: .select
        case .attach: .success
        }
    }
}

/// Tap: a new chat. Long press: a menu with a new temporary chat.
struct NewChatButton: View, Equatable {
    let act: (ChatAction) -> Void

    nonisolated static func == (_: Self, _: Self) -> Bool { true }

    var body: some View {
        Menu {
            Button { act(.temporary) } label: {
                Label(uiString("new_temporary_chat", table: .chat), image: "temporary")
            }
        } label: {
            Glyph("note_pencil", size: 23)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        } primaryAction: {
            act(.new)
        }
        .menuStyle(.button)
        .buttonStyle(.pressable(.icon))
        .duskHover()
        .accessibilityLabel(uiString("new_chat", table: .chat))
        .accessibilityIdentifier("newChat")
        .accessibilityAction(named: uiString("new_temporary_chat", table: .chat)) { act(.temporary) }
    }
}

/// The ⋯ menu: Rename, Search in chat, Artifacts, Add to project (only outside a project), Delete.
struct ChatMenu: View, Equatable {
    let chat: Int64
    let inProject: Bool
    /// The chat's turn is running, so it may not move to a project.
    let busy: Bool
    let projects: [Project]
    let act: (ChatAction) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.chat == b.chat && a.inProject == b.inProject && a.busy == b.busy && a.projects == b.projects
    }

    var body: some View {
        Menu {
            Button { act(.rename) } label: { Label(uiString("rename", table: .chat), image: "pencil") }
            Button { act(.search) } label: { Label(uiString("search_in_chat", table: .chat), image: "magnifying_glass") }
            Button { act(.artifacts) } label: { Label(uiString("artifacts", table: .artifacts), image: "copy_simple") }
            if !inProject {
                Menu {
                    ForEach(projects) { project in
                        Button(project.name) { act(.attach(project.id)) }
                    }
                    if !projects.isEmpty { Divider() }
                    Button { act(.newProject) } label: { Label(uiString("new_project", table: .chat), image: "plus") }
                } label: {
                    Label(uiString("add_to_project", table: .chat), image: "folder")
                }
                .disabled(busy)
            }
            Divider()
            Button(role: .destructive) { act(.delete) } label: {
                Label(uiString("delete", table: .common), image: "trash")
            }
        } label: {
            Glyph("dots_three", size: 23)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.pressable(.icon))
        .duskHover()
        .accessibilityLabel(uiString("chat_actions", table: .chat))
        .accessibilityIdentifier("chatMore")
    }
}
