import DuskCore
import SwiftUI

/// The chat history: New chat (with a dashed bubble for a temporary chat), search, then Temporary,
/// Pinned, Projects and the other chats by day (`ChatHistory`), and at the bottom the way to
/// the terminal and the settings. The drawer in compact width, the sidebar in regular width.
struct ChatList: View {
    let s: Snapshot
    /// Shown as a drawer, with a close button.
    let closable: Bool
    @Binding var search: Bool
    /// Run a request and close the drawer (a chat was chosen).
    let select: (Request) -> Void
    /// Run a request and stay (an action on a row).
    let run: (Request) -> Void
    let open: (Page) -> Void
    let close: () -> Void
    /// Search inside saved chats (`ChatViewModel.search`) and open a message found.
    let searchMessages: (String) async -> [SearchHit]
    let openHit: (SearchHit) -> Void

    @State private var filter = ""
    @State private var folded: Set<Int64> = []
    @State private var renaming: Chat?
    @State private var title = ""
    @State private var deleting: Chat?
    @State private var forgetting: Project?
    @State private var hits: [SearchHit] = []
    @FocusState private var searching: Bool

    var body: some View {
        let history = ChatHistory(chats: s.chats, projects: s.projects, filter: filter, now: .now)
        VStack(spacing: 0) {
            HStack {
                Brand()
                Spacer()
                if closable { ActionButton("x", label: uiString("close_menu", table: .chat), action: close) }
            }
            .frame(minHeight: 44)
            .padding(EdgeInsets(top: 6, leading: 8, bottom: 8, trailing: 0))
            newChat
            field
            List {
                sections(history)
                MessageHits(query: filter, hits: hits) { hit in
                    filter = ""
                    openHit(hit)
                }
                if history.isEmpty && hits.isEmpty {
                    Text(uiString("no_chats", table: .chat))
                        .font(Dusk.text(16))
                        .foregroundStyle(Dusk.muted)
                        .padding(12)
                        .listRowStyle()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollDismissesKeyboard(.interactively)
            Dusk.line.frame(height: 1)
            SheetOption(icon: "copy_simple", title: uiString("artifacts", table: .artifacts)) { open(.artifacts) }
                .duskHover()
            SheetOption(icon: "clock", title: uiString("scheduled", table: .scheduled)) { open(.scheduled) }
                .duskHover()
            SheetOption(icon: "terminal_window", title: uiString("terminal", table: .common)) { open(.terminal) }
                .duskHover()
            SheetOption(icon: "gear_six", title: uiString("settings", table: .common)) { open(.settings) }
                .duskHover()
        }
        .padding(.horizontal, 14)
        .onChange(of: search, initial: true) { focusSearch() }
        .task(id: filter) {
            if let found = await MessageHits.load(filter, search: searchMessages) { hits = found }
        }
        .alert(uiString("rename", table: .chat), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { chat in
            TextField(uiString("title", table: .chat), text: $title)
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("save", table: .common)) {
                if !title.isBlank {
                    Haptics.play(.success)
                    run(.renameChat(id: chat.id, text: String(title.prefix(80))))
                }
            }
        }
        .alert(uiString("delete_question", table: .chat), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { chat in
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("delete_chat", table: .chat), role: .destructive) {
                Haptics.play(.destructive)
                run(.deleteChat(id: chat.id))
            }
        } message: { chat in
            Text(deleteHint(chat))
        }
        .alert(uiString("forget_project", table: .projects), isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { project in
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("forget_project", table: .projects), role: .destructive) {
                Haptics.play(.destructive)
                run(.forgetProject(id: project.id))
            }
        } message: { project in
            Text(uiString("forget_hint", table: .projects, project.name))
        }
    }

    // MARK: Top

    /// "New chat" outside the projects, and beside it the chat that leaves nothing behind: a
    /// dashed bubble, filled while such a chat is open, as in the desktop app.
    private var newChat: some View {
        HStack(spacing: 0) {
            SheetOption(icon: "plus", title: uiString("new_chat", table: .chat), color: Dusk.amber) {
                filter = ""
                select(.start(project: nil, temporary: false))
            }
            .duskHover()
            .accessibilityIdentifier("newChat")
            ActionButton(s.temporary && s.project == nil ? "temporary_fill" : "temporary",
                         label: uiString("new_temporary_chat", table: .chat), tint: Dusk.iris) {
                filter = ""
                select(.start(project: nil, temporary: true))
            }
            .accessibilityHint(uiString("temporary_hint", table: .chat))
            .accessibilityIdentifier("newTemporaryChat")
        }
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
        .background(Dusk.surface, in: .rounded(.medium))
        .padding(.vertical, 8)
    }

    // MARK: Sections

    @ViewBuilder private func sections(_ history: ChatHistory) -> some View {
        if !history.temporary.isEmpty {
            Section { rows(history.temporary) } header: { caption(uiString("section_temporary", table: .chat)) }
        }
        if !history.pinned.isEmpty {
            Section { rows(history.pinned, naming: true) } header: { caption(uiString("section_pinned", table: .chat)) }
        }
        if !history.projects.isEmpty || filter.isBlank {
            Section {
                ForEach(history.projects) { entry in
                    let isFolded = folded.contains(entry.id) && filter.isBlank
                    ProjectRow(project: entry.project, folded: isFolded,
                               temporaryOpen: s.temporary && s.project?.id == entry.id,
                               fold: { toggle(entry.id) },
                               start: { select(.start(project: entry.id, temporary: $0)) },
                               edit: { open(.projects) }, forget: { forgetting = entry.project })
                        .listRowStyle()
                    if !isFolded {
                        rows(entry.chats, indent: 18)
                    }
                }
            } header: {
                HStack(spacing: 0) {
                    caption(uiString("projects", table: .common))
                    ActionButton("plus", label: uiString("add_project", table: .projects), tint: Dusk.muted) { open(.newProject) }
                        .accessibilityIdentifier("addProject")
                }
            }
        }
        ForEach(history.recent) { group in
            Section { rows(group.chats) } header: { caption(Self.title(group.period)) }
        }
    }

    private static func title(_ period: ChatHistory.Period) -> String {
        switch period {
        case .today: uiString("period_today", table: .chat)
        case .yesterday: uiString("period_yesterday", table: .chat)
        case .week: uiString("period_week", table: .chat)
        case .month: uiString("period_month", table: .chat)
        case .older: uiString("period_older", table: .chat)
        }
    }

    private func rows(_ chats: [Chat], naming: Bool = false, indent: CGFloat = 0) -> some View {
        ForEach(chats) { chat in
            ChatRow(chat: chat, selected: chat.id == s.active, generating: s.generating == chat.id,
                    project: naming ? s.project(for: chat.id)?.name : nil, projects: s.projects, act: perform)
                .padding(.leading, indent)
                .listRowStyle()
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(Dusk.text(13, .medium))
            .foregroundStyle(Dusk.muted)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .padding(.leading, 8)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Actions

    private func perform(_ action: RowAction) {
        switch action {
        case let .open(chat):
            Haptics.play(.select)
            filter = ""
            select(.select(id: chat.id))
        case let .rename(chat):
            Haptics.play(.select)
            title = chat.title
            renaming = chat
        case let .pin(chat):
            Haptics.play(.toggle(on: !chat.pinned))
            run(.pinChat(id: chat.id, pinned: !chat.pinned))
        case let .move(chat, project):
            Haptics.play(.success)
            run(.attach(chat: chat.id, project: project))
        case let .delete(chat):
            Haptics.play(.warning)
            deleting = chat
        }
    }

    private func toggle(_ project: Int64) {
        Haptics.play(.select)
        withMotion(Motion.smooth) {
            if folded.contains(project) { folded.remove(project) } else { folded.insert(project) }
        }
    }

    private func deleteHint(_ chat: Chat) -> String {
        let title = chat.title.isBlank ? uiString("new_chat", table: .chat) : chat.title
        return uiString("delete_hint", table: .chat, title)
            + (chat.folder.map { "\n\n" + uiString("delete_folder_hint", table: .chat, $0) } ?? "")
    }

    private func focusSearch() {
        guard search else { return }
        search = false
        // The field of a drawer that is just opening cannot take the focus in the same pass.
        Task { searching = true }
    }
}

private extension View {
    /// A row of the history list: no separators, insets or background of its own.
    func listRowStyle() -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
