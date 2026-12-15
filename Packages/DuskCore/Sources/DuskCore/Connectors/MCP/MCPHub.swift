// The MCP servers' tools for the catalog: each server's list, fetched on demand (Check in
// Settings, or before the first turn that offers it) and kept in memory for the process.
// A turn offers the tools of the servers that are on and whose host the user agreed to,
// minus the tools switched off.
import Foundation

/// What the last listing of a server found, for Settings › Connectors.
public struct MCPStatus: Sendable, Equatable {
    public struct Tool: Sendable, Equatable, Identifiable {
        /// The server's name of the tool.
        public var remote: String
        /// The name the model calls.
        public var name: String
        /// The server's description, short.
        public var about: String
        public var id: String { remote }
    }

    public var tools: [Tool]
    /// Tools listed but not offered: a name that does not fit 64 characters or clashes, or
    /// a schema past the registry's caps.
    public var skipped: [String]
    /// The server listed more tools than the client takes (`MCPClient.maxTools`).
    public var more: Bool
    public var checked: Date
}

public final class MCPHub: ToolSource, @unchecked Sendable {
    private struct Entry {
        var server: MCPServer
        var tools: [MCPTool]
        var status: MCPStatus
    }

    let client: MCPClient
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /// When listing a server before a turn last failed: not tried again for a while.
    private var failures: [String: ContinuousClock.Instant] = [:]
    private static let retryAfter: Duration = .seconds(300)
    /// How long a turn waits for servers to list their tools.
    private static let prepareLimit: Duration = .seconds(15)

    public init(web: WebClient = WebClient()) {
        client = MCPClient(web: web)
    }

    /// The last listing of server `id`; nil when it was never listed in this process.
    public func status(_ id: String) -> MCPStatus? {
        lock.withLock { entries[id]?.status }
    }

    /// Connect to `server` and list its tools now, replacing what was kept.
    @discardableResult
    public func refresh(_ server: MCPServer, secrets: any SecretStore, now: Date = Date()) async throws -> MCPStatus {
        let secret = try MCPTool.secret(for: server, in: secrets)
        await client.forget(server.id)
        let listed = try await client.tools(server, secret: secret)
        var tools: [MCPTool] = []
        var skipped: [String] = []
        var names = Set<String>()
        for entry in listed.tools {
            if let tool = MCPTool(entry, server: server, client: client), names.insert(tool.name).inserted {
                tools.append(tool)
            } else {
                skipped.append(String(entry.name.prefix(128)))
            }
        }
        let shown = tools.map { MCPStatus.Tool(remote: $0.remote, name: $0.name, about: String($0.about.prefix(200))) }
        let status = MCPStatus(tools: shown, skipped: skipped, more: listed.more, checked: now)
        lock.withLock {
            entries[server.id] = Entry(server: server, tools: tools, status: status)
            failures[server.id] = nil
        }
        return status
    }

    /// Drop what is kept of server `id` (removed or changed).
    public func forget(_ id: String) async {
        lock.withLock {
            entries[id] = nil
            failures[id] = nil
        }
        await client.forget(id)
    }

    // MARK: ToolSource

    public func tools(_ settings: Settings) -> [any AgentTool] {
        let entries = lock.withLock { self.entries }
        return Self.usable(settings).flatMap { server -> [any AgentTool] in
            guard let entry = entries[server.id], entry.server.sameEndpoint(server) else { return [] }
            return entry.tools.filter { !server.toolsOff.contains($0.remote) }
        }
    }

    public func tool(named name: String) -> (any AgentTool)? {
        lock.withLock { entries.values.lazy.compactMap { $0.tools.first { $0.name == name } }.first }
    }

    public func prepare(_ settings: Settings, services: ToolServices) async {
        let now = ContinuousClock.now
        let missing = lock.withLock {
            Self.usable(settings).filter { server in
                guard entries[server.id].map({ $0.server.sameEndpoint(server) }) != true else { return false }
                return failures[server.id].map { now - $0 > Self.retryAfter } ?? true
            }
        }
        guard !missing.isEmpty else { return }
        let secrets = services.secrets
        await withTaskGroup(of: Void.self) { group in
            for server in missing {
                group.addTask { [self] in
                    do {
                        _ = try await WebClient.deadline(Self.prepareLimit) {
                            try await self.refresh(server, secrets: secrets)
                        }
                    } catch {
                        self.lock.withLock { self.failures[server.id] = .now }
                    }
                }
            }
        }
    }

    /// The servers a turn may use: switched on, valid, and with consent for their host.
    private static func usable(_ settings: Settings) -> [MCPServer] {
        settings.mcp.filter { server in
            server.enabled && (try? server.validate()) != nil && server.host.map(settings.consented.contains) == true
        }
    }
}
