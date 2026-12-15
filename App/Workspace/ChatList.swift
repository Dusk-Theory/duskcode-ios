import DuskCore
import SwiftUI

/// New chat, projects, search, the chats and the way to the terminal and the settings.
/// The drawer in compact width, the sidebar in regular width.
struct ChatList: View {
    let s: Snapshot
    /// Shown as a drawer, with a close button.
    let closable: Bool
    @Binding var search: Bool
    let select: (Request) -> Void
    let open: (Page) -> Void
    let close: () -> Void

    @State private var filter = ""
    @State private var projectFilter: Int64?
    @FocusState private var searching: Bool

    private var chats: [Chat] {
        s.chats.filter { chat in
            (projectFilter == nil || chat.project == projectFilter)
                && (filter.isEmpty || chat.title.localizedCaseInsensitiveContains(filter)
                    || s.project(for: chat.id)?.name.localizedCaseInsensitiveContains(filter) == true)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Brand()
                Spacer()
                if closable { ActionButton("x", label: uiString("close_menu", table: .chat), action: close) }
            }
            .frame(minHeight: 44)
            .padding(EdgeInsets(top: 6, leading: 8, bottom: 12, trailing: 0))
            SheetOption(icon: "plus", title: uiString("new_chat", table: .chat), color: Dusk.amber) {
                filter = ""
                select(.new)
            }
            .duskHover()
            .accessibilityIdentifier("newChat")
            SheetOption(icon: "folder", title: uiString("projects", table: .common), hint: s.project?.name) { open(.projects) }
                .duskHover()
                .accessibilityIdentifier("projects")
            field
            if !s.projects.isEmpty { projects }
            SheetSection(uiString("recent", table: .chat))
            ScrollView {
                LazyVStack(spacing: 0) {
                    let chats = chats
                    if chats.isEmpty {
                        Text(uiString("no_chats", table: .chat))
                            .font(Dusk.text(16))
                            .foregroundStyle(Dusk.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    ForEach(chats) { chat in
                        SheetOption(title: chat.title.isBlank
                                        ? uiString("new_chat", table: .chat) : chat.title,
                                    selected: chat.id == s.active,
                                    hint: s.generating == chat.id ? uiString("generating", table: .chat) : s.project(for: chat.id)?.name) {
                            filter = ""
                            select(.select(id: chat.id))
                        }
                        .duskHover()
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            Dusk.line.frame(height: 1)
            SheetOption(icon: "terminal_window", title: uiString("terminal", table: .common)) { open(.terminal) }
                .duskHover()
            SheetOption(icon: "gear_six", title: uiString("settings", table: .common)) { open(.settings) }
                .duskHover()
        }
        .padding(.horizontal, 14)
        .onChange(of: s.projects) { projectFilter = nil }
        .onChange(of: search, initial: true) { focusSearch() }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Glyph("magnifying_glass", size: 19, color: Dusk.muted)
            TextField("", text: $filter, prompt: Text(uiString("search", table: .chat)).foregroundStyle(Dusk.muted))
                .font(Dusk.text(15))
                .foregroundStyle(Dusk.ink)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searching)
                .accessibilityLabel(uiString("search", table: .chat))
        }
        .padding(12)
        .background(Dusk.surface, in: RoundedRectangle(cornerRadius: 12))
        .padding(.vertical, 8)
    }

    /// "All" and one chip per project: show only that project's chats.
    private var projects: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip(uiString("all_messages", table: .chat), nil)
                ForEach(s.projects) { project in chip(project.name, project.id) }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, _ id: Int64?) -> some View {
        let selected = projectFilter == id
        return Button {
            projectFilter = id
        } label: {
            Text(title)
                .font(Dusk.text(14, .medium))
                .foregroundStyle(selected ? Dusk.amber : Dusk.secondary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .background(selected ? Dusk.amber.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? .clear : Dusk.muted.opacity(0.5), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .duskHover()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func focusSearch() {
        guard search else { return }
        search = false
        // The field of a drawer that is just opening cannot take the focus in the same pass.
        Task { searching = true }
    }
}
