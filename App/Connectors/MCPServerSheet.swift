// One MCP server: its address and key, consent for its host before the first save, Check
// (connect and list the tools), a switch per tool and for the whole server, and Remove.
// Saving checks at once, so the list shows what the model will get. The key lives in this
// view's state only until it is saved to the Keychain through the engine.
import DuskCore
import SwiftUI

struct MCPServerSheet: View {
    let s: Snapshot
    let vm: ChatViewModel

    @State private var server: MCPServer
    @State private var key = ""
    @State private var status: MCPStatus?
    @State private var message = ""
    @State private var busy = false
    @State private var consent = false
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss

    init(s: Snapshot, vm: ChatViewModel, server: MCPServer) {
        self.s = s
        self.vm = vm
        _server = State(initialValue: server)
        _status = State(initialValue: server.id.isEmpty ? nil : vm.mcpStatus(server.id))
    }

    /// The server as stored now; nil until the first save.
    private var stored: MCPServer? { s.settings.mcp.first { $0.id == server.id && !server.id.isEmpty } }
    private var changed: Bool {
        guard let stored else { return true }
        return !key.isEmpty || stored.name != server.name || stored.url != server.url || stored.local != server.local
            || stored.header != server.header
    }
    private var ready: Bool {
        !busy && !MCPServer.slug(server.name).isEmpty && !server.url.isBlank
            && (key.isEmpty || MCPServer.cleanSecret(key) != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                fields
                checkSection
                if let stored, let status { tools(stored, status) }
                if stored != nil {
                    Section {
                        Button(uiString("mcp_remove", table: .connectors), role: .destructive) { confirmRemove = true }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Dusk.panel)
            .navigationTitle(uiString(stored == nil ? "mcp_add" : "mcp_edit", table: .connectors))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(uiString("close", table: .common)) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(uiString("save", table: .common), action: save).disabled(!ready || !changed)
                }
            }
            .alert(uiString("mcp_consent", table: .connectors, server.host ?? ""), isPresented: $consent) {
                Button(uiString("cancel", table: .common), role: .cancel) {}
                Button(uiString("consent_agree", table: .settings), action: send)
            } message: {
                Text(uiString("mcp_disclosure", table: .connectors))
            }
            .confirmationDialog(uiString("mcp_remove", table: .connectors), isPresented: $confirmRemove) {
                Button(uiString("mcp_remove", table: .connectors), role: .destructive, action: remove)
            }
        }
        .tint(Dusk.amber)
        .preferredColorScheme(.dark)
        .onDisappear { key = "" }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField(uiString("mcp_name", table: .connectors), text: $server.name)
                .font(Dusk.mono(15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("https://…/mcp", text: $server.url)
                .font(Dusk.mono(15))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle(uiString("mcp_local", table: .connectors), isOn: $server.local)
        }
        Section {
            TextField(uiString("mcp_header", table: .connectors), text: $server.header)
                .font(Dusk.mono(15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !server.header.isEmpty {
                let saved = stored.map(vm.hasMCPSecret) == true
                SecureField(uiString(saved ? "mcp_key_saved" : "mcp_key", table: .connectors), text: $key)
                    .textContentType(.password)
                    .privacySensitive()
            }
        } footer: {
            Text(uiString("mcp_key_hint", table: .connectors))
        }
    }

    @ViewBuilder private var checkSection: some View {
        Section {
            if let stored {
                Toggle(uiString("mcp_enabled", table: .connectors), isOn: Binding(get: { stored.enabled }, set: { on in
                    run { try await vm.setMCPServer(stored.id, enabled: on) }
                }))
                Button(uiString("mcp_check", table: .connectors), action: check).disabled(busy || changed)
            }
            if busy {
                Text(uiString("mcp_checking", table: .connectors)).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
            } else if !message.isEmpty {
                Text(message).font(Dusk.text(13)).foregroundStyle(Dusk.red)
            } else if stored != nil, status == nil {
                Text(uiString("mcp_not_checked", table: .connectors)).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
            }
        }
    }

    private func tools(_ stored: MCPServer, _ status: MCPStatus) -> some View {
        Section {
            ForEach(status.tools) { tool in
                Toggle(isOn: Binding(get: { !stored.toolsOff.contains(tool.remote) }, set: { on in
                    run { try await vm.setMCPTool(server: stored.id, tool: tool.remote, on: on) }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.name).font(Dusk.mono(14))
                        if !tool.about.isEmpty {
                            Text(tool.about).font(Dusk.text(12)).foregroundStyle(Dusk.muted).lineLimit(2)
                        }
                    }
                }
            }
        } header: {
            Text(uiString("mcp_tools_count", table: .connectors, status.tools.count))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if !status.skipped.isEmpty {
                    Text(uiString("mcp_skipped", table: .connectors, status.skipped.prefix(8).joined(separator: ", ")))
                }
                if status.more { Text(uiString("mcp_more", table: .connectors)) }
            }
        }
    }

    private func save() {
        if let host = server.host, s.settings.consented.contains(host) {
            send()
        } else {
            consent = true
        }
    }

    /// Save, then check at once.
    private func send() {
        let typed = key.isEmpty ? nil : key
        let draft = server
        run {
            let saved = try await vm.saveMCPServer(draft, secret: typed)
            server = saved
            key = ""
            status = try await vm.checkMCPServer(saved.id)
        }
    }

    private func check() {
        let id = server.id
        run { status = try await vm.checkMCPServer(id) }
    }

    private func remove() {
        let id = server.id
        run {
            try await vm.removeMCPServer(id)
            dismiss()
        }
    }

    /// One engine call with the busy line; a failure shows on the page.
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await work()
            } catch {
                message = mcpMessage(error)
            }
        }
    }
}
