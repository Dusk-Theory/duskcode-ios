// The settings: a grouped list of pages as in the original (Agent, Safety, App) with
// search; a stack on iPhone, a split view on iPad. Edits collect in a `SettingsDraft` and
// are saved together; providers, prompts and access modes save on their own.
import DuskCore
import SwiftUI

struct SettingsPanel: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// The page to open on, e.g. Models when the user tapped Connect.
    let start: SettingsPage?
    let close: () -> Void

    @State private var draft: SettingsDraft
    @State private var path: [SettingsPage] = []
    @State private var selection: SettingsPage?
    @State private var query = ""
    @Environment(\.horizontalSizeClass) private var width

    init(s: Snapshot, vm: ChatViewModel, start: SettingsPage?, close: @escaping () -> Void) {
        self.s = s
        self.vm = vm
        self.start = start
        self.close = close
        _draft = State(initialValue: SettingsDraft(s.settings))
        _path = State(initialValue: start.map { [$0] } ?? [])
        _selection = State(initialValue: start ?? .models)
    }

    var body: some View {
        Group {
            if width == .regular {
                NavigationSplitView {
                    menu.navigationTitle(uiString("settings", table: .common))
                } detail: {
                    NavigationStack { page(selection ?? .models) }
                }
            } else {
                NavigationStack(path: $path) {
                    menu
                        .navigationTitle(uiString("settings", table: .common))
                        .navigationDestination(for: SettingsPage.self) { page($0) }
                }
            }
        }
        .tint(Dusk.amber)
        .wornColorScheme()
    }

    // MARK: Menu

    private var menu: some View {
        // Only the iPad sidebar selects. A list with any selection binding, even a constant
        // one, takes the tap of a `NavigationLink(value:)` as a selection, so on iPhone the
        // link would never push.
        List(selection: width == .regular ? $selection : nil) {
            Group {
                if query.isBlank {
                    ForEach(SettingsGroup.allCases, id: \.self) { group in
                        Section(group.title) {
                            ForEach(group.pages) { page in link(page) { label(page.title, page.icon, hint: hint(page)) } }
                        }
                    }
                } else {
                    let found = SettingRow.allCases.filter { $0.matches(query, title: $0.title) }
                    if found.isEmpty { Text(uiString("nothing_found", table: .settings)).foregroundStyle(Dusk.muted) }
                    ForEach(found) { row in
                        link(row.page) { label(row.title, row.page.icon, hint: row.page.title) }
                    }
                }
            }
            // The sidebar of iPad keeps the system rows, which show the selection.
            .listRowBackground(width == .regular ? nil : Dusk.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Dusk.panel)
        .searchable(text: $query, prompt: uiString("search_settings", table: .settings))
        .toolbar { toolbar }
    }

    @ViewBuilder private func link(_ page: SettingsPage, @ViewBuilder label: () -> some View) -> some View {
        if width == .regular {
            label().tag(page)
        } else {
            NavigationLink(value: page, label: label)
        }
    }

    private func label(_ title: String, _ icon: String, hint: String?) -> some View {
        HStack(spacing: 12) {
            Glyph(icon, size: 19, color: Dusk.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Dusk.text(16))
                if let hint, !hint.isEmpty {
                    Text(hint).font(Dusk.text(13)).foregroundStyle(Dusk.muted).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func hint(_ page: SettingsPage) -> String? {
        switch page {
        case .models: s.remote ? s.settings.remoteModel : uiString("disconnected", table: .settings)
        case .approvals: uiString(vm.commands.mode.title, table: .terminal)
        case .modes: s.settings.mode.title
        case .prompt: s.settings.prompt.isBlank ? uiString("disabled", table: .settings)
            : uiPlural("characters", count: s.settings.prompt.count, table: .settings)
        default: nil
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(uiString("close", table: .common), action: close)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(uiString("save", table: .common)) {
                if let page = draft.save(vm, remote: s.remote, done: close) {
                    Haptics.play(.error)
                    open(page)
                } else {
                    Haptics.play(.success)
                }
            }
            .disabled(!draft.changed || draft.steps.isEmpty || draft.output.isEmpty)
        }
    }

    private func open(_ page: SettingsPage) {
        query = ""
        if width == .regular { selection = page } else { path = [page] }
    }

    // MARK: Pages

    @ViewBuilder private func page(_ page: SettingsPage) -> some View {
        Group {
            switch page {
            // These present sheets, alerts or a file picker, so they build their own form.
            case .models: ModelsPage(s: s, vm: vm, draft: draft, connect: start == .models && s.settings.profiles.isEmpty)
            case .connectors: ConnectorsPage(s: s, vm: vm, draft: draft)
            case .chat: ChatPage(s: s, vm: vm, draft: draft)
            case .skills: CatalogPage(kind: .skill, vm: vm, draft: draft)
            case .agents: CatalogPage(kind: .agent, vm: vm, draft: draft)
            case .tools: form(page) { ToolsPage(draft: draft) }
            case .prompt: form(page) { SystemPromptPage(draft: draft) }
            case .modes: form(page) { ModesPage(draft: draft) }
            case .scheduled: form(page) { Section { ScheduledPage(s: s, vm: vm) } }
            case .approvals: form(page) { ApprovalsPage(s: s, vm: vm, draft: draft) }
            case .limits: form(page) { LimitsPage(s: s, draft: draft) }
            case .secrets: form(page) { SecretsPage(s: s, vm: vm) }
            case .appearance: form(page) { AppearancePage(s: s, vm: vm, draft: draft) }
            case .language: form(page) { LanguagePage(draft: draft) }
            case .notifications, .usage: form(page) { SystemPage(page: page, draft: draft) }
            case .setup: form(page) { SetupSettingsPage(vm: vm) }
            case .logs: form(page) { LogsPage() }
            case .licenses: form(page) { LicensesPage() }
            }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
    }

    private func form(_ page: SettingsPage, @ViewBuilder rows: () -> some View) -> some View {
        SettingsForm(page: page, draft: draft, content: rows)
    }
}

/// One settings page: its sections in the app's form, under the message of a field that failed
/// the last Save.
///
/// A page that presents a sheet, an alert or a file picker attaches it to this form, never to
/// a `Section`: a form copies a section's modifiers onto each of its rows, header and footer,
/// and the copies race to present. The loser of that race closed the whole Settings sheet.
struct SettingsForm<Content: View>: View {
    let page: SettingsPage
    let draft: SettingsDraft
    @ViewBuilder let content: Content

    var body: some View {
        DuskForm {
            if let failure = draft.failure, failure.page == page {
                Section { Text(diagnostic(failure.code)).foregroundStyle(Dusk.red) }
            }
            content
        }
    }
}
