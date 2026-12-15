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
    /// The height the sheet rests at, once the user drags it (`detents`).
    @State private var detent: PresentationDetent?

    /// The active chat's session folder, if it has one yet.
    private var folder: String? { s.chats.first { $0.id == s.active }?.folder }

    var body: some View {
        if page == .settings || page == .provider {
            // The settings bring their own navigation, search and toolbar.
            SettingsPanel(s: s, vm: vm, start: page == .provider ? .models : nil) { show(nil) }
                .id(page)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Dusk.panel)
                .modifier(FormSizing())
        } else {
            scrolled
        }
    }

    private var scrolled: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(Dusk.text(22, .semibold))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Button {
                        Haptics.play(.tap)
                        show(nil)
                    } label: {
                        Glyph("x", size: 18, color: Dusk.muted)
                            .frame(width: 44, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable(.icon))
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
        .presentationDetents(detents, selection: Binding(get: { detent ?? resting }, set: { detent = $0 }))
        .haptic(.snap, trigger: detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(Dusk.surface)
        .modifier(FormSizing())
        .wornColorScheme()
    }

    private var title: String {
        switch page {
        case .projects: uiString("projects", table: .common)
        case .addProject, .newProject: uiString("add_project", table: .projects)
        case .changes: uiString("changes", table: .activity)
        case .artifacts: uiString("artifacts", table: .artifacts)
        case .scheduled: uiString("scheduled", table: .scheduled)
        case .tasks: uiString("tasks", table: .activity)
        case .navigator: uiString("navigator", table: .chat)
        case .model, .effort: uiString("model_effort", table: .settings)
        case .context: uiString("context", table: .common)
        case .settings, .provider: uiString("settings", table: .common)
        case .chat: s.title
        case .rename: uiString("chat_title", table: .chat)
        case .delete: uiString("delete_question", table: .chat)
        case .prompts: uiString("examples", table: .composer)
        case .terminal: uiString("terminal", table: .common)
        case .permissions: uiString("mode_access", table: .modes)
        }
    }

    /// Lists open at half height; anything with a text field needs the room above the keyboard.
    private var detents: Set<PresentationDetent> {
        switch page {
        case .chat, .delete, .prompts, .permissions, .tasks: [.medium, .large]
        default: [.large]
        }
    }

    /// Where the sheet opens: the lower of its heights.
    private var resting: PresentationDetent {
        detents.contains(.medium) ? .medium : .large
    }

    private func run(_ request: Request) {
        vm.execute(request) { show(nil) }
    }

    private var permissions: some View {
        SheetOption(icon: s.mode.icon, title: uiString("mode_access", table: .modes),
                    hint: s.mode.title + " · " + uiString(vm.commands.mode(for: s).title, table: .terminal)) {
            show(.permissions)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .navigator:
            MessageIndex(s: s) { id in
                show(nil)
                ChatNavigation.shared.jump(to: id)
            }
        case .model, .effort:
            ModelSheet(s: s, vm: vm, show: show)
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
        case .artifacts:
            ArtifactsPage(s: s, vm: vm)
        case .scheduled:
            ScheduledPage(s: s, vm: vm) { show(nil) }
        case .tasks:
            TasksPage(tasks: s.tasks ?? [])
        case .settings, .provider:
            EmptyView()
        case .permissions:
            CommandPermissions(s: s, vm: vm, show: show)
        case .terminal:
            // Never a sheet: `Workspace` shows the terminal through `terminalHost`.
            EmptyView()
        case .chat:
            SheetOption(icon: "folder", title: uiString("projects", table: .common), hint: s.project?.name) { show(.projects) }
            SheetOption(icon: "diff", title: uiString("changes", table: .activity)) { show(.changes) }
            SheetOption(icon: "copy_simple", title: uiString("artifacts", table: .artifacts)) { show(.artifacts) }
            if let tasks = s.tasks {
                SheetOption(icon: "list", title: uiString("tasks", table: .activity),
                            hint: "\(tasks.filter(\.done).count)/\(tasks.count)") { show(.tasks) }
            }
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
                SheetLink(uiString("delete_chat", table: .chat), color: Dusk.red, haptic: .destructive) { run(.delete) }
            }
            .padding(.top, 16)
        case .prompts:
            PromptsSheet(s: s, vm: vm, show: show)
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
