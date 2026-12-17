// Safety › Approvals (what commands may do without asking), Limits (sizes and waits) and
// Secrets (which keys are stored; never their values).
import DuskCore
import DuskShell
import SwiftUI

struct ApprovalsPage: View {
    let s: Snapshot
    let vm: ChatViewModel
    @Bindable var draft: SettingsDraft

    var body: some View {
        Section {
            AccessModes(s: s, gate: vm.commands, scope: .global, current: vm.commands.mode) { mode in
                vm.commands.choose(s, mode ?? .ask)
            } enableTools: {
                var settings = s.settings
                settings.terminalTool = true
                vm.execute(.configure(settings: settings, remote: s.remote, key: nil))
            }
        } header: {
            Text(SettingRow.accessMode.title)
        } footer: {
            if vm.commands.saveFailed {
                Text(uiString("access_save_failed", table: .settings))
            } else {
                Text(uiString("access_scope", table: .settings))
            }
        }
        Section {
            TextField(SettingRow.steps.title, text: Binding(get: { draft.steps }, set: { draft.steps = SettingsDraft.digits($0, 6) }))
                .keyboardType(.numberPad)
            Picker(SettingRow.steps.title, selection: $draft.steps) {
                Text("100").tag("100")
                Text("500").tag("500")
                Text(uiString("no_limit", table: .settings)).tag("0")
            }
            .pickerStyle(.segmented)
        } header: {
            Text(SettingRow.steps.title)
        } footer: {
            Text(uiString("command_budget_hint", table: .settings))
        }
    }
}

struct LimitsPage: View {
    let s: Snapshot
    @Bindable var draft: SettingsDraft

    var body: some View {
        Section {
            let current = draft.settings.remoteModel == s.settings.remoteModel && draft.settings.endpoint == s.settings.endpoint
            Text(uiString("auto_limit", table: .settings) + (current ? draft.settings.windowDescription : uiString("after_save", table: .settings)))
                .font(Dusk.text(14)).foregroundStyle(Dusk.secondary)
            TextField(SettingRow.outputLimit.title, text: Binding(get: { draft.output }, set: { draft.output = SettingsDraft.digits($0, 7) }))
                .keyboardType(.numberPad)
        } header: {
            Text(SettingRow.window.title)
        }
        Section(SettingRow.serverTimeout.title) {
            seconds($draft.settings.timeout, 5...600, "server_wait")
        }
        Section(SettingRow.commandTimeout.title) {
            seconds($draft.settings.commandTimeout, 1...Settings.maxCommandTimeout, "command_wait")
        }
        Section {
            Stepper(value: $draft.settings.maxAgentsAtWork, in: Settings.agentsAtWork) {
                Text(uiPlural("agents_at_once", count: draft.settings.maxAgentsAtWork, table: .settings))
                    .font(Dusk.text(14))
            }
        } header: {
            Text(SettingRow.agentsAtWork.title)
        } footer: {
            Text(uiString("agents_limit_hint", table: .settings))
        }
    }

    private func seconds(_ value: Binding<Int>, _ range: ClosedRange<Int>, _ key: String) -> some View {
        VStack(alignment: .leading) {
            Text(uiString(key, table: .settings, value.wrappedValue)).font(Dusk.text(14))
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .accessibilityLabel(uiString(key, table: .settings, value.wrappedValue))
        }
    }
}

struct SecretsPage: View {
    let s: Snapshot
    let vm: ChatViewModel

    @State private var names: [String] = []
    @State private var confirmAll = false

    var body: some View {
        Section {
            if names.isEmpty { Text(uiString("no_keys", table: .settings)).foregroundStyle(Dusk.muted) }
            ForEach(names, id: \.self) { name in
                let profile = s.settings.profiles.first { SecretBinding.provider($0.id) == name }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile?.name ?? name).font(Dusk.text(16))
                        Text(profile?.host ?? uiString("orphan_key", table: .settings)).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
                    }
                    Spacer()
                    Button(uiString("clear", table: .settings), role: .destructive) { clear(name, profile) }
                        .buttonStyle(.borderless)
                }
            }
        } header: {
            Text(SettingRow.keys.title)
        } footer: {
            Text(uiString("keys_hint", table: .settings))
        }
        Section {
            Button(uiString("forget_all", table: .settings), role: .destructive) { confirmAll = true }
                .disabled(names.isEmpty && s.settings.profiles.isEmpty)
        }
        .task { names = vm.keys.names() }
        .alert(uiString("forget_all_question", table: .settings), isPresented: $confirmAll) {
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("forget_all", table: .settings), role: .destructive, action: forgetAll)
        } message: {
            Text(uiString("forget_all_hint", table: .settings))
        }
    }

    /// Remove the stored key and the one in memory; the provider stays saved and asks for
    /// its key again.
    private func clear(_ name: String, _ profile: ProviderProfile?) {
        do { try vm.keys.secrets.delete(name) } catch { vm.error = uiString("key_failed", table: .settings) }
        if let profile { vm.execute(.unlock(endpoint: profile.endpoint, key: "")) }
        names = vm.keys.names()
    }

    private func forgetAll() {
        for profile in s.settings.profiles { vm.execute(.forgetProvider(id: profile.id)) }
        do { try vm.keys.forgetAll() } catch { vm.error = uiString("key_failed", table: .settings) }
        names = vm.keys.names()
    }
}
