// Connect or edit a provider: any OpenAI-compatible server by its name, endpoint and key, a
// Check that lists the server's models before anything is saved, then consent to send
// chats to that host.
// The key lives in this view's state only and is gone when the sheet closes.
import DuskCore
import SwiftUI

struct ProviderForm: View {
    let s: Snapshot
    let vm: ChatViewModel

    @State private var profile: ProviderProfile
    @State private var proxyDraft: String
    @State private var key = ""
    @State private var found: [ModelInfo] = []
    /// The endpoint and key the list in `found` came from; a change asks for a new Check.
    @State private var checked: (endpoint: String, key: String, proxies: [String], keyless: Bool)?
    @State private var status = ""
    @State private var checking = false
    @State private var query = ""
    @State private var consent = false
    @Environment(\.dismiss) private var dismiss

    init(s: Snapshot, vm: ChatViewModel, profile: ProviderProfile) {
        self.s = s
        self.vm = vm
        _proxyDraft = State(initialValue: profile.proxyText)
        _profile = State(initialValue: profile)
    }

    private var isNew: Bool { !s.settings.profiles.contains { $0.id == profile.id } || profile.id.isEmpty }
    /// An edited profile keeps its key unless the endpoint changes.
    private var needsKey: Bool {
        !profile.keyless && (isNew || s.settings.profiles.first { $0.id == profile.id }?.endpoint != profile.endpoint)
    }
    private var current: Bool { checked?.endpoint == profile.endpoint && checked?.key == key && checked?.proxies == profile.proxies && checked?.keyless == profile.keyless }
    private var ready: Bool {
        profile.validProxies && !profile.name.isBlank && !profile.model.isBlank && !profile.endpoint.isBlank && (!needsKey || !key.isEmpty)
            && (current || !isNew)
    }

    var body: some View {
        NavigationStack {
            DuskForm {
                Section {
                    TextField(uiString("provider_name", table: .settings), text: $profile.name)
                    TextField("https://…/v1", text: $profile.endpoint)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !profile.keyless {
                        SecureField(uiString(needsKey ? "api_key" : "key_saved", table: .settings), text: $key)
                            .textContentType(.password)
                            .privacySensitive()
                    }
                    Toggle(uiString("keyless", table: .settings), isOn: $profile.keyless)
                    Toggle(uiString("local_http", table: .settings), isOn: $profile.local)
                } footer: {
                    Text(uiString(profile.local ? "local_hint" : "key_stored", table: .settings))
                }
                Section {
                    TextField("socks5h://127.0.0.1:1080", text: $proxyDraft, axis: .vertical)
                        .privacySensitive()
                        .lineLimit(2...6)
                        .font(Dusk.mono(14))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: proxyDraft) { _, value in profile.proxyText = value }
                } header: {
                    Text(uiString("proxy_pool", table: .settings))
                } footer: {
                    Text(uiString(profile.validProxies ? "proxy_hint" : "proxy_invalid", table: .settings))
                        .foregroundStyle(profile.validProxies ? Dusk.muted : Dusk.red)
                }
                Section {
                    Button(uiString("check", table: .settings), action: check)
                        .disabled(checking || !profile.validProxies || profile.endpoint.isBlank || (needsKey && key.isEmpty))
                    if !status.isEmpty { Text(diagnostic(status)).font(Dusk.text(13)).foregroundStyle(Dusk.muted) }
                    TextField(uiString("model_id", table: .settings), text: $profile.model)
                        .font(Dusk.mono(15))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if found.count > 6 { TextField(uiString("find_model", table: .settings), text: $query) }
                    ForEach(found.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }) { model in
                        modelRow(model)
                    }
                } footer: {
                    Text(uiString("check_hint", table: .settings))
                }
            }
            .navigationTitle(uiString(isNew ? "add_provider" : "edit", table: .settings))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(uiString("cancel", table: .common)) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(uiString("save", table: .common), action: save).disabled(!ready)
                }
            }
            .alert(uiString("consent_title", table: .settings, profile.host ?? ""), isPresented: $consent) {
                Button(uiString("cancel", table: .common), role: .cancel) {}
                Button(uiString("consent_agree", table: .settings), action: send)
            } message: {
                Text(uiString("provider_disclosure", table: .settings))
            }
        }
        .tint(Dusk.amber)
        .wornColorScheme()
        .onChange(of: profile.endpoint) { invalidateCheck() }
        .onChange(of: profile.keyless) { invalidateCheck() }
        .onChange(of: profile.proxies) { invalidateCheck() }
        .onChange(of: key) { invalidateCheck() }
        .onDisappear { key = "" }
    }

    private func invalidateCheck() {
        checked = nil
        found = []
        status = ""
    }

    private func modelRow(_ model: ModelInfo) -> some View {
        let hidden = profile.hidden.contains(model.id)
        return Button { profile.model = model.id } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.id).font(Dusk.mono(14)).foregroundStyle(hidden ? Dusk.muted : Dusk.ink)
                    if let limit = model.limit {
                        Text(uiString("model_window", table: .settings, uiNumber(limit))).font(Dusk.text(12)).foregroundStyle(Dusk.muted)
                    }
                }
                Spacer()
                if model.id == profile.model { Glyph("check", size: 16, color: Dusk.amber) }
            }
        }
        .buttonStyle(.pressable(.row))
        .contextMenu {
            Button(uiString(hidden ? "show_model" : "hide_model", table: .settings)) {
                if hidden { profile.hidden.removeAll { $0 == model.id } } else { profile.hidden.append(model.id) }
            }
        }
    }

    private func check() {
        checking = true
        status = uiString("checking", table: .settings)
        let endpoint = profile.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = key
        let draft = profile
        Task {
            defer { checking = false }
            do {
                let models = try await vm.models(endpoint: endpoint, key: draft.keyless ? "" : (typed.isEmpty ? nil : typed), proxies: draft.proxies)
                guard draft == profile, key == typed else { status = ""; return }
                found = models
                checked = (profile.endpoint, typed, draft.proxies, draft.keyless)
                status = uiString("models_count", table: .settings, models.count)
                Haptics.play(.success)
                if profile.model.isBlank, let first = models.first { profile.model = first.id }
            } catch {
                guard draft == profile, key == typed else { status = ""; return }
                found = []
                status = (error as? DuskError)?.code ?? error.localizedDescription
                Haptics.play(.error)
            }
        }
    }

    private func save() {
        if let host = profile.host, s.settings.consented.contains(host) { send() } else { consent = true }
    }

    private func send() {
        if profile.id.isEmpty { profile.id = UUID().uuidString.lowercased() }
        let typed = key.isEmpty || profile.keyless ? nil : key
        vm.execute(.saveProvider(profile: profile, key: typed)) { dismiss() }
    }
}
