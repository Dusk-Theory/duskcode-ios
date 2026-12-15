// Agent › Models (providers, the default model and effort) and Agent › Tools (the
// terminal tool, the default shell, a-Shell).
import DuskCore
import SwiftUI

struct ModelsPage: View {
    let s: Snapshot
    let vm: ChatViewModel
    @Bindable var draft: SettingsDraft
    /// Open the form for a new provider at once (the user tapped Connect).
    let connect: Bool

    @State private var editing: ProviderProfile?
    @State private var forgetting: ProviderProfile?

    var body: some View {
        Section {
            ForEach(s.settings.profiles) { profile in
                Button { vm.execute(.selectProvider(id: profile.id)) } label: {
                    ProviderRow(profile: profile, active: s.remote && profile.id == s.settings.provider)
                }
                .buttonStyle(.pressable(.row))
                .contextMenu {
                    Button(uiString("edit", table: .settings)) { editing = profile }
                    Button(uiString("forget_provider", table: .settings), role: .destructive) { forgetting = profile }
                }
                .swipeActions {
                    Button(uiString("forget_provider", table: .settings), role: .destructive) { forgetting = profile }
                    Button(uiString("edit", table: .settings)) { editing = profile }
                }
            }
            Button(uiString("add_provider", table: .settings)) { editing = ProviderProfile.preset(.openai) }
        } header: {
            Text(SettingRow.providers.title)
        } footer: {
            Text(uiString(s.settings.profiles.isEmpty ? "offline_hint" : "providers_hint", table: .settings))
        }
        if s.remote, let active = s.settings.activeProfile {
            Section(SettingRow.defaultModel.title) {
                TextField(uiString("model_id", table: .settings), text: $draft.settings.remoteModel)
                    .font(Dusk.mono(15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Models(endpoint: active.endpoint, key: nil, vm: vm) { draft.settings.remoteModel = $0 }
            }
        }
        Section {
            EffortSlider(effort: draft.settings.sendEffort ? draft.settings.effort : Settings.defaultEffort,
                         model: draft.settings.remoteModel) { level in
                draft.settings.effort = level
                draft.settings.sendEffort = level != Settings.defaultEffort
            }
            Toggle(SettingRow.stream.title, isOn: $draft.settings.stream)
        } footer: {
            Text(uiString("effort_hint", table: .settings))
        }
        .sheet(item: $editing) { profile in
            ProviderForm(s: s, vm: vm, profile: profile)
        }
        .alert(uiString("forget_question", table: .settings, forgetting?.name ?? ""),
               isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { profile in
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("forget_provider", table: .settings), role: .destructive) { vm.execute(.forgetProvider(id: profile.id)) }
        } message: { _ in
            Text(uiString("provider_forget_hint", table: .settings))
        }
        .task {
            if connect { editing = ProviderProfile.preset(.openai) }
        }
    }
}

/// A saved provider in a list: name, host and model, a check when it is the active one.
struct ProviderRow: View {
    let profile: ProviderProfile
    let active: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name).font(Dusk.text(16))
                Text([profile.host ?? profile.endpoint, profile.model].joined(separator: " · "))
                    .font(Dusk.text(13))
                    .foregroundStyle(Dusk.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if active { Glyph("check", size: 18, color: Dusk.amber) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct ToolsPage: View {
    let s: Snapshot
    @Bindable var draft: SettingsDraft

    @State private var shortcut = AShellShortcut.configuredName()

    private func environment(_ external: Bool) -> String { external ? "a-Shell" : "iOS" }

    var body: some View {
        Section {
            Toggle(SettingRow.terminalTool.title, isOn: $draft.settings.terminalTool)
        } footer: {
            Text(uiString("tools_hint", table: .settings))
        }
        Section {
            ForEach(ToolCatalog.standard.tools, id: \.name) { tool in
                Toggle(isOn: enabled(tool.name)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.name).font(Dusk.mono(15))
                        Text(Self.access(tool.access)).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
                    }
                }
            }
        } header: {
            Text(uiString("tool_switches", table: .settings))
        }
        .disabled(!draft.settings.terminalTool)
        Section {
            Picker(SettingRow.environment.title, selection: $draft.settings.termux) {
                Text(environment(false)).tag(false)
                Text(environment(true)).tag(true)
            }
            .pickerStyle(.segmented)
            .haptic(.select, trigger: draft.settings.termux)
            if let project = s.project {
                Text(uiString("project_override", table: .settings, project.name, environment(s.shell)))
                    .font(Dusk.text(13)).foregroundStyle(Dusk.muted)
            }
        } header: {
            Text(SettingRow.environment.title)
        } footer: {
            Text(uiString("builtin_shell_hint", table: .settings))
        }
        if draft.settings.termux || s.project?.termux == true {
            Section(SettingRow.shortcut.title) {
                TextField(AShellShortcut.shortcutName, text: $shortcut)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(saveShortcut)
                    .onDisappear(perform: saveShortcut)
                AShellAccess()
            }
        }
    }

    /// A tool's switch: on unless its name is in `toolsOff`.
    private func enabled(_ name: String) -> Binding<Bool> {
        Binding(get: { !draft.settings.toolsOff.contains(name) }, set: { on in
            draft.settings.toolsOff.removeAll { $0 == name }
            if !on { draft.settings.toolsOff.append(name) }
        })
    }

    /// What a tool may touch and whether it asks, in a few words.
    static func access(_ access: ToolAccess) -> String {
        switch access {
        case .read: uiString("tool_access_read", table: .settings)
        case .write: uiString("tool_access_write", table: .settings)
        case .network: uiString("tool_access_network", table: .settings)
        case .shell: uiString("tool_access_shell", table: .settings)
        }
    }

    /// The name lives in the Keychain (`ProtectedPreferences`), not in the settings record.
    private func saveShortcut() {
        let name = String(shortcut.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
        try? ProtectedPreferences().set(name.isEmpty || name == AShellShortcut.shortcutName ? nil : name, for: .shortcutName)
    }
}
