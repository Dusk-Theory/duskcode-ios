// The content of every `Page`.
import DuskCore
import SwiftUI

/// Content of one sheet. `show(nil)` closes, `show(page)` switches; `jump` scrolls the
/// transcript to a message index. Requests go through `vm.execute(_:success:)`, closing on
/// success.
///
/// On iPhone the short pages open at half height and the forms at full height; on iPad the
/// system shows the same content as a form sheet.
struct Sheet: View {
    let page: Page
    let s: Snapshot
    let vm: ChatViewModel
    let jump: (Int) -> Void
    let show: (Page?) -> Void

    @Environment(\.openURL) private var openURL

    /// The active chat's session folder, if it has one yet.
    private var folder: String? { s.chats.first { $0.id == s.active }?.folder }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(Dusk.text(22, .semibold))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Button { show(nil) } label: {
                        Glyph("x", size: 18, color: Dusk.muted)
                            .frame(width: 44, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(uiString("close", table: .common))
                }
                .padding(.leading, 6)
                .padding(.bottom, 16)
                content
            }
            .padding(EdgeInsets(top: 24, leading: 18, bottom: 24, trailing: 18))
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(page)
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationBackground(Dusk.surface)
        .modifier(FormSizing())
        .preferredColorScheme(.dark)
    }

    private var title: String {
        switch page {
        case .projects: uiString("projects", table: .common)
        case .addProject, .newProject: uiString("add_project", table: .projects)
        case .changes: uiString("changes", table: .activity)
        case .navigator: uiString("navigator", table: .chat)
        case .model: uiString("model", table: .composer)
        case .effort: uiString("effort", table: .composer)
        case .context: uiString("context", table: .common)
        case .settings, .provider: uiString("settings", table: .common)
        case .chat: s.title
        case .rename: uiString("chat_title", table: .chat)
        case .delete: uiString("delete_question", table: .chat)
        case .prompts: uiString("examples", table: .composer)
        case .terminal: uiString("terminal", table: .common)
        case .permissions: uiString("permissions", table: .terminal)
        }
    }

    /// Lists open at half height; anything with a text field needs the room above the keyboard.
    private var detents: Set<PresentationDetent> {
        switch page {
        case .effort, .chat, .delete, .prompts, .permissions: [.medium, .large]
        default: [.large]
        }
    }

    private func run(_ request: Request) {
        vm.execute(request) { show(nil) }
    }

    private var permissions: some View {
        SheetOption(icon: "terminal_window", title: uiString("permissions", table: .terminal), hint: uiString(vm.commands.mode.title, table: .terminal)) {
            show(.permissions)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .navigator:
            MessageIndex(s: s) { index in
                show(nil)
                jump(index)
            }
        case .model:
            if s.remote {
                SheetOption(icon: "globe", title: s.model, selected: true, hint: "Chat Completions") { show(.settings) }
                Models(endpoint: s.settings.endpoint, key: nil, vm: vm) { model in
                    var settings = s.settings
                    settings.remoteModel = model
                    run(.configure(settings: settings, remote: true, key: nil))
                }
            }
            SheetRule()
            SheetOption(icon: "gear_six", title: uiString("setup_provider", table: .composer)) { show(.provider) }
        case .effort:
            ForEach(Settings.efforts, id: \.self) { effort in
                SheetOption(icon: "gauge", title: effortTitle(effort),
                            selected: s.settings.effort == effort) {
                    var settings = s.settings
                    settings.effort = effort
                    run(.configure(settings: settings, remote: s.remote, key: nil))
                }
            }
            if s.remote, !s.settings.sendEffort { Hint(uiString("effort_disabled", table: .composer)) }
        case .context:
            ContextPanel(s: s, vm: vm, run: run)
        case .projects:
            Projects(s: s, vm: vm, show: show)
        case .addProject:
            Projects(s: s, vm: vm, show: show, creating: .attach)
        case .newProject:
            Projects(s: s, vm: vm, show: show, creating: .newChat)
        case .changes:
            ChangeHistory(s: s)
        case .settings, .provider:
            SettingsPanel(s: s, vm: vm, connect: page == .provider) { show(nil) }
        case .permissions:
            CommandPermissions(s: s, gate: vm.commands, show: show)
        case .terminal:
            // Never a sheet: `Workspace` shows the terminal through `terminalHost`.
            EmptyView()
        case .chat:
            SheetOption(icon: "folder", title: uiString("projects", table: .common), hint: s.project?.name) { show(.projects) }
            SheetOption(icon: "diff", title: uiString("changes", table: .activity)) { show(.changes) }
            if let folder, let url = ChatFolders.filesURL(folder) {
                SheetOption(icon: "folder", title: uiString("chat_folder", table: .chat), hint: folder) { openURL(url) }
            }
            if !s.messages.isEmpty {
                SheetOption(icon: "magnifying_glass", title: uiString("navigator", table: .chat)) { show(.navigator) }
            }
            permissions
            SheetOption(icon: "pencil", title: uiString("rename", table: .chat)) { show(.rename) }
            SheetOption(icon: "gear_six", title: uiString("settings", table: .common)) { show(.settings) }
            SheetOption(icon: "trash", title: uiString("delete", table: .common), color: Dusk.red) { show(.delete) }
        case .rename:
            RenamePage(initial: s.title) { run(.rename(text: $0)) }
        case .delete:
            Text(uiString("delete_hint", table: .chat, s.title)
                 + (folder.map { "\n\n" + uiString("delete_folder_hint", table: .chat, $0) } ?? ""))
                .font(Dusk.text(16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            HStack(spacing: 8) {
                Spacer()
                SheetLink(uiString("cancel", table: .common)) { show(nil) }
                SheetLink(uiString("delete_chat", table: .chat), color: Dusk.red) { run(.delete) }
            }
            .padding(.top, 16)
        case .prompts:
            ForEach([uiString("example_button", table: .composer), uiString("example_plan", table: .composer), uiString("example_pwd", table: .composer)], id: \.self) { text in
                SheetOption(icon: "terminal_window", title: text) {
                    vm.edit([vm.draft, text].filter { !$0.isBlank }.joined(separator: "\n"))
                    show(nil)
                }
            }
        }
    }
}

/// iPad: a form sheet sized for forms instead of the wide page sheet of iPadOS 18.
private struct FormSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.presentationSizing(.form)
        } else {
            content
        }
    }
}
