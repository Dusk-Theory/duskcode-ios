// Remote MCP servers (Settings › Connectors): save, switch, remove and check. These are
// the only ways `Settings.mcp` changes; `.configure` keeps the stored list. A server's key
// goes to the `SecretStore` bound to its URL and never into the settings record.
import Foundation

extension Engine {
    /// Add (an empty id) or update a server and record consent to send tool calls to its
    /// host; the user agreed before the app asked. `secret` nil keeps the saved key, "" or a
    /// server without a header removes it. Returns the server as saved. `dusk.invalid_mcp`
    /// for a server that does not validate, a taken name, or more than `MCPServer.limit`.
    @discardableResult
    public func saveMCPServer(_ input: MCPServer, secret: String?) async throws -> MCPServer {
        guard let store else { throw DuskError.notOpen }
        var server = input
        server.name = MCPServer.slug(server.name)
        server.url = OpenAIProvider.trimSlashes(server.url.trimmingCharacters(in: .whitespacesAndNewlines))
        server.header = server.header.trimmingCharacters(in: .whitespaces)
        if server.id.isEmpty { server.id = UUID().uuidString.lowercased() }
        try server.validate()
        var settings = try store.settings()
        guard !settings.mcp.contains(where: { $0.name == server.name && $0.id != server.id }) else { throw DuskError.invalidMCP }
        let old = settings.mcp.first { $0.id == server.id }
        if let index = settings.mcp.firstIndex(where: { $0.id == server.id }) {
            settings.mcp[index] = server
        } else {
            guard settings.mcp.count < MCPServer.limit else { throw DuskError.invalidMCP }
            settings.mcp.append(server)
        }
        if let host = server.host, !settings.consented.contains(host) { settings.consented.append(host) }
        try settings.validate(remote: false)
        try saveMCPSecret(server, secret: secret, moved: old.map { $0.url != server.url } ?? false)
        try store.configure(settings)
        if let old, !old.sameEndpoint(server) { await dependencies.mcp.forget(server.id) }
        announceSettings(store)
        return server
    }

    /// Remove server `id`, its key and its tool list.
    public func removeMCPServer(id: String) async throws {
        guard let store else { throw DuskError.notOpen }
        var settings = try store.settings()
        guard let index = settings.mcp.firstIndex(where: { $0.id == id }) else { return }
        let server = settings.mcp.remove(at: index)
        try store.configure(settings)
        try? dependencies.services.secrets.delete(server.secretName)
        await dependencies.mcp.forget(id)
        announceSettings(store)
    }

    /// Switch a whole server on or off.
    public func setMCPServer(id: String, enabled: Bool) throws {
        try changeMCPServer(id) { $0.enabled = enabled }
    }

    /// Switch one of a server's tools (its own name) on or off.
    public func setMCPTool(server id: String, tool: String, on: Bool) throws {
        try changeMCPServer(id) { server in
            server.toolsOff.removeAll { $0 == tool }
            if !on { server.toolsOff.append(tool) }
        }
    }

    /// Connect to server `id` and list its tools (Check). Throws `MCPError` when the server
    /// cannot be used, `dusk.stale` when there is no such server.
    public func checkMCPServer(id: String) async throws -> MCPStatus {
        guard let store else { throw DuskError.notOpen }
        guard let server = try store.settings().mcp.first(where: { $0.id == id }) else { throw DuskError.stale }
        return try await dependencies.mcp.refresh(server, secrets: dependencies.services.secrets, now: dependencies.now())
    }

    /// The last listing of server `id` in this process; nil before its first.
    public nonisolated func mcpStatus(id: String) -> MCPStatus? {
        dependencies.mcp.status(id)
    }

    /// Whether a key is saved for `server` (for its URL).
    public nonisolated func hasMCPSecret(_ server: MCPServer) -> Bool {
        (try? dependencies.services.secrets.secret(server.secretName, endpoint: server.url)) != nil
    }

    private func changeMCPServer(_ id: String, _ change: (inout MCPServer) -> Void) throws {
        guard let store else { throw DuskError.notOpen }
        var settings = try store.settings()
        guard let index = settings.mcp.firstIndex(where: { $0.id == id }) else { throw DuskError.stale }
        change(&settings.mcp[index])
        try settings.mcp[index].validate()
        try store.configure(settings)
        announceSettings(store)
    }

    /// Save, keep or remove the key. A key bound to the old URL is never sent to a new one:
    /// moving the server without a new key drops it.
    private func saveMCPSecret(_ server: MCPServer, secret: String?, moved: Bool) throws {
        let secrets = dependencies.services.secrets
        if server.header.isEmpty || secret == "" || (secret == nil && moved) {
            try? secrets.delete(server.secretName)
            return
        }
        guard let secret else { return }
        guard let clean = MCPServer.cleanSecret(secret) else { throw DuskError.invalidMCP }
        do {
            try secrets.save(clean, name: server.secretName, endpoint: server.url)
        } catch {
            throw MCPError.key
        }
    }

    /// Settings changed outside a request: the screens get the new snapshot.
    private func announceSettings(_ store: ChatRouter) {
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: nil) { broadcast(.snapshot(snapshot)) }
    }
}
