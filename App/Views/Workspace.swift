// The root screen. Header, drawer with chats
// (compact width) or NavigationSplitView sidebar (regular width), the chat column (at most
// `Dusk.columnWidth` wide) with ZoomChat + Conversation, the running-command strip and the
// Composer; presents `Sheet(page:)`, `Approval`, `CommandCheckpoint` and the error alert.
import DuskCore
import SwiftUI

struct Workspace: View {
    let vm: ChatViewModel

    @Environment(\.horizontalSizeClass) private var width
    /// The sheet's content. It stays set while the sheet closes, so the content does not
    /// vanish during the animation; switching pages swaps it in place.
    @State private var page = Page.settings
    @State private var sheet = false
    @State private var drawer = false
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var jump: Int?
    /// ⌘F was pressed: the chat list takes the focus into its search field.
    @State private var search = false

    var body: some View {
        ZStack {
            Dusk.sky.ignoresSafeArea()
            if let s = vm.state {
                if width == .regular {
                    NavigationSplitView(columnVisibility: $columns) {
                        chats(s, closable: false)
                            .background(Dusk.panel.ignoresSafeArea())
                            .hideNavigationBar()
                            .navigationSplitViewColumnWidth(Dusk.drawerWidth)
                    } detail: {
                        chat(s).hideNavigationBar()
                    }
                    .navigationSplitViewStyle(.balanced)
                } else {
                    chat(s)
                        .overlay(alignment: .leading) { edge }
                        .overlay { drawerLayer(s) }
                }
            } else {
                ProgressView()
            }
        }
        .watchKeyboard()
        .onChange(of: width) { drawer = false }
        .background { shortcuts }
        .overlay { commandDialog }
        // The question is drawn over the workspace, so an open sheet makes way for it.
        .onChange(of: asking) { if asking { show(nil) } }
        // A tapped run notification shows the chat, not whatever covered it, unless that
        // is a sheet with unsaved input.
        .onChange(of: vm.reveal) {
            if sheet, page.holdsInput { return }
            show(nil)
        }
        .sheet(isPresented: $sheet) {
            if let s = vm.state {
                Sheet(page: page, s: s, vm: vm, jump: { jump = $0 }, show: show)
                    .id(page)
                    .tint(Dusk.amber)
                    .foregroundStyle(Dusk.ink)
            }
        }
        .alert(uiString("error", table: .common), isPresented: Binding(get: { vm.error != nil }, set: { if !$0 { dismissError() } })) {
            Button(vm.state == nil ? uiString("retry", table: .chat) : uiString("close", table: .common)) { dismissError() }
        } message: {
            Text(diagnostic(vm.error ?? ""))
        }
    }

    private func show(_ value: Page?) {
        hideKeyboard()
        drawer = false
        if let value { page = value }
        sheet = value != nil
    }

    private func dismissError() {
        vm.error = nil
        if vm.state == nil { vm.retry() }
    }

    // MARK: Chat column

    private func chat(_ s: Snapshot) -> some View {
        VStack(spacing: 0) {
            Header(s: s, usage: vm.estimate ?? s.usage, mode: vm.commands.mode, menu: toggleChats, show: { show($0) })
            Dusk.line.frame(height: 1)
            VStack(spacing: 0) {
                ZoomChat(saved: s.settings.zoom, save: { vm.execute(.zoom(percent: $0)) }) {
                    Conversation(s: s, vm: vm, jump: $jump)
                }
                .id(s.active)
                if let command = s.command, !vm.commands.needsApproval(command) {
                    Button {
                        show(.terminal)
                    } label: {
                        HStack(spacing: 8) {
                            Glyph("terminal_window", size: 17, color: Dusk.amber)
                            Text(command.text.split(whereSeparator: \.isNewline)
                                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? "")
                                .font(Dusk.mono(13))
                                .foregroundStyle(Dusk.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .duskHover()
                    .accessibilityLabel(uiString("terminal", table: .common))
                }
                Composer(vm: vm, s: s, show: { show($0) })
            }
            .frame(maxWidth: Dusk.columnWidth)
            .frame(maxWidth: .infinity)
        }
        .background(Dusk.sky.ignoresSafeArea())
    }

    private func toggleChats() {
        hideKeyboard()
        if width == .regular {
            withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
        } else {
            drawer = true
        }
    }

    // MARK: Chat list

    private func chats(_ s: Snapshot, closable: Bool) -> some View {
        ChatList(s: s, closable: closable, search: $search,
                 select: { request in
                     vm.execute(request)
                     drawer = false
                 },
                 open: { show($0) }, close: { drawer = false })
    }

    /// The drawer of the compact layout: a scrim and the chat list sliding in from the side.
    private func drawerLayer(_ s: Snapshot) -> some View {
        ZStack(alignment: .leading) {
            if drawer {
                Button {
                    drawer = false
                } label: {
                    Color.black.opacity(0.5).ignoresSafeArea()
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(uiString("close_menu", table: .chat))
                .transition(.opacity)
                HStack(spacing: 0) {
                    chats(s, closable: true)
                        .frame(maxWidth: Dusk.drawerWidth)
                        .background(Dusk.panel.ignoresSafeArea())
                        .gesture(DragGesture(minimumDistance: 24).onEnded { drag in
                            if drag.translation.width < -60, abs(drag.translation.height) < 80 { drawer = false }
                        })
                    Spacer(minLength: 56)
                }
                .transition(.move(edge: .leading))
            }
        }
        .animation(.easeOut(duration: 0.22), value: drawer)
    }

    /// A strip along the leading edge: swipe from it to open the drawer.
    private var edge: some View {
        Color.clear
            .frame(width: 12)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 16).onEnded { drag in
                if drag.translation.width > 40, abs(drag.translation.height) < 80 {
                    hideKeyboard()
                    drawer = true
                }
            })
            .accessibilityHidden(true)
    }

    // MARK: Commands of the model

    /// The model's command waits for the user: a pause, or an approval.
    private var asking: Bool {
        guard let command = vm.state?.command else { return false }
        return vm.commands.pause != nil || vm.commands.needsApproval(command)
    }

    /// The question about the model's command. Both views draw their own scrim and card.
    @ViewBuilder private var commandDialog: some View {
        if let command = vm.state?.command {
            if let pause = vm.commands.pause {
                CommandCheckpoint(cmd: command, reason: pause, vm: vm)
            } else if vm.commands.needsApproval(command) {
                Approval(cmd: command, vm: vm).id(command.id)
            }
        }
    }

    // MARK: Keyboard

    /// ⌘N new chat, ⌘F search chats, ⌘, settings. ⌘↩ belongs to the send button.
    private var shortcuts: some View {
        Group {
            Button(uiString("new_chat", table: .chat)) {
                guard vm.state != nil else { return }
                drawer = false
                vm.execute(.new)
            }
            .keyboardShortcut("n", modifiers: .command)
            Button(uiString("search", table: .chat)) {
                guard vm.state != nil else { return }
                search = true
                if width == .regular {
                    columns = .all
                } else {
                    hideKeyboard()
                    drawer = true
                }
            }
            .keyboardShortcut("f", modifiers: .command)
            Button(uiString("settings", table: .common)) {
                if vm.state != nil { show(.settings) }
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private struct Header: View {
    let s: Snapshot
    let usage: Usage
    let mode: CommandMode
    let menu: () -> Void
    let show: (Page) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ActionButton("list", label: uiString("chat_list", table: .chat), action: menu)
            Button {
                show(.chat)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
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
            if !s.messages.isEmpty {
                ActionButton("magnifying_glass", label: uiString("navigator", table: .chat), tint: Dusk.secondary) { show(.navigator) }
            }
            ring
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
        return base + (s.project.map { " · " + $0.name } ?? "")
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

/// New chat, projects, search, the chats and the way to the terminal and the settings.
/// The drawer in compact width, the sidebar in regular width.
private struct ChatList: View {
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
                        SheetOption(title: chat.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
