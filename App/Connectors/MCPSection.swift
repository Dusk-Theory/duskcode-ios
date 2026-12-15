// Settings › Connectors › MCP servers: the saved servers and Add. A tap opens the server's
// sheet (`MCPServerSheet`); the list itself changes only through the engine, so it is
// read from the snapshot, not from the settings draft.
import DuskCore
import SwiftUI

struct MCPSection: View {
    let s: Snapshot
    let vm: ChatViewModel

    @State private var editing: MCPServer?

    var body: some View {
        Section {
            ForEach(s.settings.mcp) { server in
                Button { editing = server } label: { row(server) }
                    .buttonStyle(.pressable(.row))
            }
            if s.settings.mcp.count < MCPServer.limit {
                Button(uiString("mcp_add", table: .connectors)) {
                    editing = MCPServer(name: "", url: "")
                }
            }
        } header: {
            Text(uiString("mcp_servers", table: .connectors))
        } footer: {
            Text(uiString("mcp_hint", table: .connectors))
        }
        .sheet(item: Binding(get: { editing.map(Editing.init) }, set: { editing = $0?.server })) { item in
            MCPServerSheet(s: s, vm: vm, server: item.server)
        }
    }

    private func row(_ server: MCPServer) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).font(Dusk.mono(15)).foregroundStyle(server.enabled ? Dusk.ink : Dusk.muted)
                Text(server.host ?? server.url).font(Dusk.text(12)).foregroundStyle(Dusk.muted)
            }
            Spacer()
            if let status = vm.mcpStatus(server.id) {
                let on = status.tools.filter { !server.toolsOff.contains($0.remote) }.count
                Text(uiString("mcp_tools_count", table: .connectors, on)).font(Dusk.text(12)).foregroundStyle(Dusk.muted)
            }
        }
        .contentShape(Rectangle())
    }

    /// A sheet item: a new server has no id yet, so the sheet is keyed by a fresh one.
    private struct Editing: Identifiable {
        let server: MCPServer
        let id: String

        init(_ server: MCPServer) {
            self.server = server
            id = server.id.isEmpty ? "new" : server.id
        }
    }
}
