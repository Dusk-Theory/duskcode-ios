// The root screen. Header, the sliding history drawer and side panel (compact width) or the
// NavigationSplitView sidebar and inspector column (regular width), the chat column (at most `Dusk.columnWidth` wide) with ZoomChat +
// Conversation, the running-command strip and the Composer; presents `Sheet(page:)`,
// `Approval`, `CommandCheckpoint` and the error alert.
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
    /// The side panel slid in over the chat (compact width).
    @State private var panel = false
    /// The side panel's column beside the chat (regular width), kept across launches.
    @AppStorage("inspector.column") private var column = false
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var jump: Int?
    /// ⌘F was pressed: the chat list takes the focus into its search field.
    @State private var search = false
    /// The terminal is shown (`terminalHost`), instead of a sheet.
    @State private var terminal = false
    /// Find in the active chat (⌘F, the ⋯ menu).
    @State private var find = FindState()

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
                            .inspector(isPresented: $column) {
                                inspector(s)
                                    .background(Dusk.panel.ignoresSafeArea())
                                    .inspectorColumnWidth(min: Inspector.minWidth, ideal: Inspector.width,
                                                          max: Inspector.maxWidth)
                            }
                    }
                    .navigationSplitViewStyle(.balanced)
                } else {
                    SlidingDrawer(open: $drawer, pullable: !panel) {
                        SlidingDrawer(open: $panel, edge: .trailing, maxWidth: Inspector.drawerWidth,
                                      closeLabel: uiString("close_side_panel", table: .inspector), pullable: !drawer) {
                            chat(s)
                        } menu: {
                            inspector(s)
                        }
                    } menu: {
                        chats(s, closable: true)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .watchKeyboard()
        .onChange(of: width) {
            drawer = false
            panel = false
        }
        .background { shortcuts }
        .overlay { commandDialog.motion(Motion.panel, value: asking) }
        // The question is drawn over the workspace, so an open sheet makes way for it.
        .onChange(of: asking) { if asking { show(nil) } }
        // A tapped run notification shows the chat, not whatever covered it, unless that
        // is a sheet with unsaved input.
        .onChange(of: vm.reveal) {
            if sheet, page.holdsInput { return }
            show(nil)
        }
        // `[page]` reads the page in `body`: otherwise the content, built later, sees the page
        // of the last render, and Connect opened the settings menu instead of Models.
        .sheet(isPresented: $sheet) { [page] in
            if let s = vm.state {
                Sheet(page: page, s: s, vm: vm, jump: { jump = $0 }, show: show)
                    .id(page)
                    .toggleStyle(.haptic)
                    .tint(Dusk.amber)
                    .foregroundStyle(Dusk.ink)
            }
        }
        .haptic(trigger: vm.error) { _, error in error == nil ? nil : .error }
        .alert(uiString("error", table: .common), isPresented: Binding(get: { vm.error != nil }, set: { if !$0 { dismissError() } })) {
            if vm.error == DuskError.unsupportedPictures.code {
                Button(uiString("send_without_images", table: .chat)) { vm.execute(.resend(images: false)) }
            }
            Button(vm.state == nil ? uiString("retry", table: .chat) : uiString("close", table: .common)) { dismissError() }
        } message: {
            Text(diagnostic(vm.error ?? ""))
        }
    }

    private func show(_ value: Page?) {
        hideKeyboard()
        drawer = false
        panel = false
        if value == .terminal {
            sheet = false
            terminal = true
            return
        }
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
            IncidentBanner(watch: .shared)
            VStack(spacing: 0) {
                Header(s: s, mode: vm.commands.mode(for: s), menu: toggleChats, panel: togglePanel,
                       show: { show($0) }, act: perform)
                Dusk.line.frame(height: 1)
            }
            if find.open {
                VStack(spacing: 0) {
                    FindBar(find: find, messages: s.messages)
                    Dusk.line.frame(height: 1)
                }
                .entrance(.rise)
            }
            VStack(spacing: 0) {
                ZoomChat(saved: s.settings.zoom, save: { vm.execute(.zoom(percent: $0)) }) {
                    Conversation(s: s, vm: vm, jump: $jump)
                }
                .id(s.active)
                .environment(find)
                if let command = s.command, command.isTerminal, !vm.commands.needsApproval(command) {
                    Button {
                        Haptics.play(.tap)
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
                    .buttonStyle(.pressable(.row))
                    .duskHover()
                    .accessibilityLabel(uiString("terminal", table: .common))
                    .entrance(.rise)
                }
                TaskBoardCard(tasks: s.tasks ?? []) { show(.tasks) }
                AwayCard(s: s, vm: vm)
                Composer(vm: vm, s: s, show: { show($0) })
            }
            .frame(maxWidth: Dusk.columnWidth)
            .frame(maxWidth: .infinity)
        }
        .background(Dusk.sky.ignoresSafeArea())
        .motion(Motion.smooth, value: find.open)
        .motion(Motion.smooth, value: s.command?.id)
        .onChange(of: s.active) { find.close() }
        .terminalHost(open: $terminal, vm: vm, show: { show($0) })
    }

    /// A button of the top bar. Reads the current state, as the Equatable menus keep the
    /// closure of their last redraw.
    private func perform(_ action: ChatAction) {
        guard let s = vm.state else { return }
        Haptics.play(action.haptic)
        switch action {
        case .new: vm.execute(.new)
        case .temporary: vm.execute(.start(project: s.project?.id, temporary: true))
        case .rename: show(.rename)
        case .search: find.show()
        case .artifacts: show(.artifacts)
        case let .attach(project): vm.execute(.attach(chat: s.active, project: project))
        case .newProject: show(.addProject)
        case .delete: show(.delete)
        }
    }

    private func toggleChats() {
        hideKeyboard()
        if width == .regular {
            withMotion(Motion.panel) { columns = columns == .detailOnly ? .all : .detailOnly }
        } else {
            drawer = true
        }
    }

    private func togglePanel() {
        hideKeyboard()
        if width == .regular {
            withMotion(Motion.panel) { column.toggle() }
        } else {
            panel.toggle()
        }
    }

    // MARK: Side panel

    /// The chat's side panel. Background jobs come in through `jobs:` once the shell runs
    /// them; until then the Jobs module stays hidden.
    private func inspector(_ s: Snapshot) -> some View {
        Inspector(s: s, vm: vm, jobs: [])
    }

    // MARK: Chat list

    private func chats(_ s: Snapshot, closable: Bool) -> some View {
        ChatList(s: s, closable: closable, search: $search,
                 select: { request in
                     vm.execute(request)
                     drawer = false
                 },
                 run: { vm.execute($0) },
                 open: { show($0) }, close: { drawer = false },
                 searchMessages: { await vm.search($0) }, openHit: openHit)
    }

    /// Open the chat of a message found by the search and jump to the message.
    private func openHit(_ hit: SearchHit) {
        Haptics.play(.select)
        hideKeyboard()
        drawer = false
        if hit.chat == vm.state?.active {
            ChatNavigation.shared.jump(to: hit.message)
        } else {
            vm.execute(.select(id: hit.chat)) { ChatNavigation.shared.jump(to: hit.message) }
        }
    }

    // MARK: Commands of the model

    /// The model's command waits for the user: a pause, or an approval.
    private var asking: Bool {
        guard let command = vm.state?.command else { return false }
        return vm.commands.pause != nil || vm.commands.needsApproval(command)
    }

    /// The question about the model's command. Both views draw their own scrim and card.
    private var commandDialog: some View {
        CommandQuestion(vm: vm)
    }

    // MARK: Keyboard

    /// ⌘N new chat, ⌘⇧N temporary chat, ⌘F find in the chat, ⇧⌘F search chats, ⌘, settings.
    /// ⌘↩ belongs to the send button; ⌘G and Esc belong to the find bar.
    private var shortcuts: some View {
        Group {
            Button(uiString("new_chat", table: .chat)) {
                guard vm.state != nil else { return }
                drawer = false
                Haptics.play(.tap)
                vm.execute(.new)
            }
            .keyboardShortcut("n", modifiers: .command)
            Button(uiString("new_temporary_chat", table: .chat)) {
                drawer = false
                perform(.temporary)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button(uiString("find_in_chat", table: .search)) {
                guard vm.state != nil else { return }
                drawer = false
                find.show()
            }
            .keyboardShortcut("f", modifiers: .command)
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
            .keyboardShortcut("f", modifiers: [.command, .shift])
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
