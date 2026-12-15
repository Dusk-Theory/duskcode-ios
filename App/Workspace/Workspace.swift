// The root screen. Header, drawer with chats (compact width) or NavigationSplitView sidebar
// (regular width), the chat column (at most `Dusk.columnWidth` wide) with ZoomChat +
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
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var jump: Int?
    /// ⌘F was pressed: the chat list takes the focus into its search field.
    @State private var search = false
    /// The terminal is shown (`terminalHost`), instead of a sheet.
    @State private var terminal = false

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
            Header(s: s, usage: vm.estimate ?? s.usage, mode: vm.commands.mode, menu: toggleChats, show: { show($0) },
                   act: perform)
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
        .terminalHost(open: $terminal, vm: vm, show: { show($0) })
    }

    /// A button of the top bar. Reads the current state, as the Equatable menus keep the
    /// closure of their last redraw.
    private func perform(_ action: ChatAction) {
        guard let s = vm.state else { return }
        switch action {
        case .new: vm.execute(.new)
        case .temporary: vm.execute(.start(project: s.project?.id, temporary: true))
        case .rename: show(.rename)
        case .search: show(.navigator)
        case let .attach(project): vm.execute(.attach(chat: s.active, project: project))
        case .newProject: show(.addProject)
        case .delete: show(.delete)
        }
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
        return vm.commands.pause != nil || vm.commands.unavailable == command.id || vm.commands.needsApproval(command)
    }

    /// The question about the model's command. Both views draw their own scrim and card.
    private var commandDialog: some View {
        CommandQuestion(vm: vm, setup: { show(.settings) })
    }

    // MARK: Keyboard

    /// ⌘N new chat, ⌘⇧N temporary chat, ⌘F search chats, ⌘, settings. ⌘↩ belongs to the
    /// send button.
    private var shortcuts: some View {
        Group {
            Button(uiString("new_chat", table: .chat)) {
                guard vm.state != nil else { return }
                drawer = false
                vm.execute(.new)
            }
            .keyboardShortcut("n", modifiers: .command)
            Button(uiString("new_temporary_chat", table: .chat)) {
                drawer = false
                perform(.temporary)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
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
