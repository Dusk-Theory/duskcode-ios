// Settings: provider (endpoint, key, model,
// catalog), appearance (language, text size, code wrap), system prompt, limits, terminal
// and tools (environment, a-Shell setup, steps), background activity.
import DuskCore
import SwiftUI
import UIKit

/// The provider's model list with a load button; `select` gets the chosen id.
struct Models: View {
    let endpoint: String
    let key: String?
    let vm: ChatViewModel
    let select: (String) -> Void

    @State private var choices: [ModelInfo] = []
    /// A diagnostic code or plain text, translated when shown.
    @State private var status = ""
    @State private var loading = false
    @State private var query = ""
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetLink(uiString("load_models", table: .settings), action: load)
                .disabled(loading || endpoint.isBlank)
            if !status.isEmpty { Hint(diagnostic(status)) }
            if !choices.isEmpty {
                if choices.count > 6 {
                    SheetField(label: uiString("find_model", table: .settings), value: $query, code: true)
                }
                let found = choices.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }
                BoundedScroll(maxHeight: 220) {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { model in
                            SheetOption(icon: "cpu", title: model.id, hint: model.limit.map { uiString("model_window", table: .settings, $0) }) {
                                select(model.id)
                                reset()
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: endpoint) { reset() }
        .onChange(of: key) { reset() }
        .onDisappear { request?.cancel() }
    }

    private func reset() {
        request?.cancel()
        choices = []
        status = ""
        query = ""
        loading = false
    }

    private func load() {
        request?.cancel()
        loading = true
        status = uiString("checking", table: .settings)
        request = Task {
            do {
                let found = try await vm.models(endpoint: endpoint, key: key)
                guard !Task.isCancelled else { return }
                choices = found
                status = uiString("models_count", table: .settings, found.count)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                status = (error as? DuskError)?.code ?? error.localizedDescription
            }
            loading = false
        }
    }
}

/// What a-Shell needs before it can run commands, and where to set it up.
private struct AShellAccess: View {
    @State private var available: Bool?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if available == false {
                Hint(uiString("ashell_missing", table: .settings))
                SheetLink(uiString("get_ashell", table: .settings)) { open("https://apps.apple.com/app/a-shell/id1473805438") }
            } else {
                Hint(uiString("ashell_setup", table: .settings, AShellShortcut.shortcutName))
                Text(AShellShortcut.shortcutName)
                    .font(Dusk.mono(14))
                    .foregroundStyle(Dusk.mint)
                    .textSelection(.enabled)
                    .padding(.horizontal, 6)
                HStack(spacing: 0) {
                    SheetLink(uiString("open_shortcuts", table: .settings)) { open("shortcuts://") }
                    SheetLink(uiString("open_ashell", table: .settings)) { open("ashell:") }
                }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let shell: any Shell = AShellShortcut()
            available = await shell.available()
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }
}

/// `connect` opens straight on the provider form (Page.provider).
struct SettingsPanel: View {
    let s: Snapshot
    let vm: ChatViewModel
    let connect: Bool
    let close: () -> Void

    @State private var prefs: Settings
    @State private var remote: Bool
    /// nil until the user types a key: the engine keeps the one it has.
    @State private var key: String?
    @State private var steps: String
    @State private var output: String
    @State private var expanded: Int
    @State private var language = AppLanguage.shared.tag
    @Environment(\.openURL) private var openURL

    init(s: Snapshot, vm: ChatViewModel, connect: Bool, close: @escaping () -> Void) {
        self.s = s
        self.vm = vm
        self.connect = connect
        self.close = close
        _prefs = State(initialValue: s.settings)
        _remote = State(initialValue: s.remote || connect)
        _steps = State(initialValue: String(s.settings.steps))
        _output = State(initialValue: String(s.settings.outputLimit))
        _expanded = State(initialValue: connect ? 1 : -1)
    }

    private static let sections: [(icon: String, title: String)] = [
        ("magnifying_glass", "appearance"),
        ("globe", "provider_model"),
        ("pencil", "system_prompt"),
        ("gauge", "limits"),
        ("terminal_window", "terminal_tools"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.sections.enumerated()), id: \.offset) { index, section in
                SheetOption(icon: section.icon, title: uiString(section.title, table: .settings),
                            color: expanded == index ? Dusk.amber : Dusk.ink, hint: hint(index)) {
                    withAnimation(.easeOut(duration: 0.2)) { expanded = expanded == index ? -1 : index }
                }
                .accessibilityAddTraits(.isHeader)
                if expanded == index {
                    VStack(alignment: .leading, spacing: 0) {
                        switch index {
                        case 0: appearance
                        case 1: provider
                        case 2: prompt
                        case 3: limits
                        default: tools
                        }
                    }
                    .padding(6)
                    .transition(.opacity)
                }
                SheetRule()
            }
            SaveButton(enabled: !output.isEmpty && !steps.isEmpty, action: save)
        }
    }

    private func save() {
        var settings = prefs
        settings.steps = Int(steps) ?? 0
        settings.outputLimit = Int(output) ?? 0
        let language = language
        vm.execute(.configure(settings: settings, remote: remote, key: key)) {
            close()
            AppLanguage.shared.apply(language)
        }
    }

    private func environment(_ external: Bool) -> String { external ? "a-Shell" : "iOS" }

    private func hint(_ index: Int) -> String {
        switch index {
        case 0: uiString("chat_zoom", table: .settings, prefs.zoom)
        case 1: remote ? (prefs.remoteModel.isEmpty ? "Chat Completions" : prefs.remoteModel) : uiString("disconnected", table: .settings)
        case 2: prefs.prompt.isEmpty ? uiString("disabled", table: .settings) : uiPlural("characters", count: prefs.prompt.count, table: .settings)
        case 3: uiString("auto_context", table: .settings)
        default: environment(prefs.termux) + (prefs.terminalTool ? " · " + uiString(vm.commands.mode.title, table: .terminal) : uiString("manual_suffix", table: .settings))
        }
    }

    // MARK: Sections

    @ViewBuilder private var appearance: some View {
        SheetSection(uiString("language", table: .settings))
        SheetSegment(labels: [uiString("system_language", table: .settings), "English", uiString("language_ru", table: .settings)],
                     current: AppLanguage.tags.firstIndex(of: language) ?? 0) { language = AppLanguage.tags[$0] }
        SheetSection(uiString("text_size", table: .settings))
        let presets = [82, 100, 125]
        SheetSegment(labels: [uiString("small", table: .settings), uiString("medium", table: .settings), uiString("large", table: .settings)],
                     current: presets.firstIndex(of: prefs.zoom) ?? -1) { prefs.zoom = presets[$0] }
        Text(uiString("sample_message", table: .settings))
            .font(Dusk.text(16 * CGFloat(prefs.zoom) / 100))
            .padding(10)
        Hint(uiString("zoom_hint", table: .settings))
        SheetToggle(title: uiString("wrap", table: .settings), enabled: $prefs.wrapCode)
    }

    @ViewBuilder private var provider: some View {
        SheetToggle(title: uiString("custom_provider", table: .settings), enabled: $remote)
        if remote {
            SheetField(label: "Base URL · https://…/v1", value: Binding(get: { prefs.endpoint }, set: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if prefs.endpoint != trimmed { key = nil }
                prefs.endpoint = trimmed
            }), kind: .url)
            SheetField(label: uiString("model_id", table: .settings), value: Binding(get: { prefs.remoteModel }, set: {
                prefs.remoteModel = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }), code: true)
            SheetField(label: key == nil && s.hasKey && prefs.endpoint == s.settings.endpoint ? uiString("key_memory", table: .settings) : uiString("api_key", table: .settings),
                       value: Binding(get: { key ?? "" }, set: { key = $0 }), kind: .secret)
            SheetToggle(title: uiString("remember_provider", table: .settings), enabled: $prefs.rememberProvider)
            Hint(uiString(prefs.rememberProvider ? "key_stored" : "key_temporary", table: .settings))
            Hint(uiString("provider_disclosure", table: .settings))
            Models(endpoint: prefs.endpoint, key: key, vm: vm) { prefs.remoteModel = $0 }
            SheetToggle(title: uiString("stream", table: .settings), enabled: $prefs.stream)
            SheetToggle(title: uiString("send_effort", table: .settings), enabled: $prefs.sendEffort)
        } else {
            Hint(uiString("offline_hint", table: .settings))
        }
    }

    @ViewBuilder private var prompt: some View {
        SheetField(label: uiString("system_instruction", table: .settings), value: $prefs.prompt, multiline: true)
        Hint(uiString("prompt_scope", table: .settings))
    }

    @ViewBuilder private var limits: some View {
        let current = prefs.remoteModel == s.settings.remoteModel && prefs.endpoint == s.settings.endpoint
        Hint(uiString("auto_limit", table: .settings) + (current ? prefs.windowDescription : uiString("after_save", table: .settings)))
        SheetField(label: uiString("output_limit", table: .settings), value: digits($output, 7), kind: .number)
        Hint(uiString("server_wait", table: .settings, prefs.timeout))
        Slider(value: Binding(get: { Double(prefs.timeout) }, set: { prefs.timeout = Int($0) }), in: 5...600, step: 1)
            .padding(.horizontal, 6)
            .accessibilityLabel(uiString("server_wait", table: .settings, prefs.timeout))
    }

    @ViewBuilder private var tools: some View {
        SheetSegment(labels: [environment(false), environment(true)], current: prefs.termux ? 1 : 0) { prefs.termux = $0 == 1 }
        if let project = s.project {
            Hint(uiString("project_override", table: .settings, project.name, environment(s.shell)))
        }
        if prefs.termux || s.project?.termux == true {
            AShellAccess()
        } else {
            Hint(uiString("builtin_shell_hint", table: .settings))
        }
        SheetToggle(title: uiString("allow_tools", table: .settings), enabled: $prefs.terminalTool)
        Hint(uiString("permissions_path", table: .settings))
        SheetField(label: uiString("command_budget", table: .settings), value: digits($steps, 6), kind: .number)
        let presets = ["100", "500", "0"]
        SheetSegment(labels: ["100", "500", uiString("no_limit", table: .settings)], current: presets.firstIndex(of: steps) ?? -1) { steps = presets[$0] }
        Hint(uiString("command_budget_hint", table: .settings))
        SheetOption(icon: "gear_six", title: uiString("agent_channel", table: .background), hint: uiString("agent_hint", table: .settings)) {
            open(UIApplication.openNotificationSettingsURLString)
        }
        Hint(uiString("command_wait", table: .settings, prefs.commandTimeout))
        Slider(value: Binding(get: { Double(prefs.commandTimeout) }, set: { prefs.commandTimeout = Int($0) }), in: 1...300, step: 1)
            .padding(.horizontal, 6)
            .accessibilityLabel(uiString("command_wait", table: .settings, prefs.commandTimeout))
        SheetOption(icon: "cpu", title: uiString("agent_battery", table: .settings), hint: uiString("agent_battery_hint", table: .settings)) {
            open(UIApplication.openSettingsURLString)
        }
    }

    /// Keeps only ASCII digits, at most `limit` of them.
    private func digits(_ text: Binding<String>, _ limit: Int) -> Binding<String> {
        Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.filter { ("0"..."9").contains($0) }.prefix(limit)) })
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }
}
