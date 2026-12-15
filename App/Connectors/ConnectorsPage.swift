// Settings › Connectors: which web tools the agent gets, which search backend answers
// (D21), and the remote MCP servers (`MCPSection`). The SearXNG address is part of the settings draft; the Brave key goes straight to
// the Keychain, bound to Brave's endpoint, and never into the settings record.
import DuskCore
import SwiftUI

struct ConnectorsPage: View {
    let s: Snapshot
    let vm: ChatViewModel
    @Bindable var draft: SettingsDraft

    @State private var key = ""
    @State private var keySaved = BraveKey.saved
    @State private var keyFailed = false
    @State private var mcp: MCPServer?

    var body: some View {
        SettingsForm(page: .connectors, draft: draft) { sections }
            .mcpServerSheet($mcp, s: s, vm: vm)
    }

    @ViewBuilder private var sections: some View {
        Section {
            Toggle(uiString("tool_web_search", table: .connectors), isOn: $draft.settings.connectors.webSearch)
            Toggle(uiString("tool_web_fetch", table: .connectors), isOn: $draft.settings.connectors.webFetch)
            Toggle(uiString("tool_images", table: .connectors), isOn: $draft.settings.connectors.images)
            Toggle(uiString("tool_open_url", table: .connectors), isOn: $draft.settings.connectors.openURL)
        } header: {
            Text(SettingRow.webConnectors.title)
        } footer: {
            Text(uiString("connectors_hint", table: .connectors))
        }
        if draft.settings.connectors.webSearch {
            Section {
                Picker(SettingRow.searchBackend.title, selection: $draft.settings.connectors.search) {
                    ForEach(ConnectorSettings.Search.allCases, id: \.self) { backend in
                        Text(backend.title).tag(backend)
                    }
                }
                .haptic(.select, trigger: draft.settings.connectors.search)
                backendFields
            } header: {
                Text(SettingRow.searchBackend.title)
            } footer: {
                Text(uiString(hint, table: .connectors))
            }
        }
        MCPSection(s: s, vm: vm, editing: $mcp)
    }

    private var hint: String {
        switch draft.settings.connectors.search {
        case .duckduckgo: "duckduckgo_hint"
        case .searxng: "searxng_hint"
        case .brave: "brave_hint"
        }
    }

    @ViewBuilder private var backendFields: some View {
        switch draft.settings.connectors.search {
        case .duckduckgo:
            EmptyView()
        case .searxng:
            TextField(uiString("searxng_url", table: .connectors), text: $draft.settings.connectors.searxng)
                .font(Dusk.mono(15))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .brave:
            LabeledContent(uiString(keySaved ? "brave_saved" : "brave_missing", table: .connectors)) {
                if keySaved {
                    Button(uiString("delete_key", table: .connectors), role: .destructive) {
                        BraveKey.delete()
                        keySaved = BraveKey.saved
                    }
                }
            }
            SecureField(uiString("brave_key", table: .connectors), text: $key)
                .font(Dusk.mono(15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(saveKey)
            Button(uiString("save_key", table: .connectors), action: saveKey)
                .disabled(BraveKey.clean(key) == nil)
            if keyFailed {
                Text(uiString("brave_key_failed", table: .connectors)).foregroundStyle(Dusk.red)
            }
        }
    }

    private func saveKey() {
        keyFailed = !BraveKey.save(key)
        if !keyFailed { key = "" }
        keySaved = BraveKey.saved
    }
}

extension ConnectorSettings.Search {
    var title: String {
        switch self {
        case .duckduckgo: uiString("backend_duckduckgo", table: .connectors)
        case .searxng: uiString("backend_searxng", table: .connectors)
        case .brave: uiString("backend_brave", table: .connectors)
        }
    }
}

/// The Brave Search key in the Keychain (`ConnectorSettings.braveSecret`).
enum BraveKey {
    static var saved: Bool {
        (try? KeychainSecretStore().secret(ConnectorSettings.braveSecret, endpoint: ConnectorSettings.braveEndpoint)) != nil
    }

    /// Printable ASCII without spaces, at most 256 characters: it goes into an HTTP header.
    static func clean(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 256, key.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else {
            return nil
        }
        return key
    }

    /// Whether the key was saved.
    static func save(_ text: String) -> Bool {
        guard let key = clean(text) else { return false }
        do {
            try KeychainSecretStore().save(key, name: ConnectorSettings.braveSecret, endpoint: ConnectorSettings.braveEndpoint)
            return true
        } catch {
            return false
        }
    }

    static func delete() {
        try? KeychainSecretStore().delete(ConnectorSettings.braveSecret)
    }
}
