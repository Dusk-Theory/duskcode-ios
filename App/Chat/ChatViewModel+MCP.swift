// Settings › Connectors › MCP servers: the engine's MCP methods. The engine sends the new
// snapshot itself, so these bypass the request queue.
import DuskCore
import Foundation

extension ChatViewModel {
    func saveMCPServer(_ server: MCPServer, secret: String?) async throws -> MCPServer {
        try await engine.saveMCPServer(server, secret: secret)
    }

    func removeMCPServer(_ id: String) async throws {
        try await engine.removeMCPServer(id: id)
    }

    func setMCPServer(_ id: String, enabled: Bool) async throws {
        try await engine.setMCPServer(id: id, enabled: enabled)
    }

    func setMCPTool(server id: String, tool: String, on: Bool) async throws {
        try await engine.setMCPTool(server: id, tool: tool, on: on)
    }

    func checkMCPServer(_ id: String) async throws -> MCPStatus {
        try await engine.checkMCPServer(id: id)
    }

    nonisolated func mcpStatus(_ id: String) -> MCPStatus? {
        engine.mcpStatus(id: id)
    }

    nonisolated func hasMCPSecret(_ server: MCPServer) -> Bool {
        engine.hasMCPSecret(server)
    }
}

/// Words for an MCP failure on the settings page. The server's own message is never shown:
/// it is untrusted text.
func mcpMessage(_ error: any Error) -> String {
    if let error = error as? DuskError { return diagnostic(error.code) }
    guard let error = error as? MCPError else { return uiString("mcp_unreachable", table: .connectors) }
    switch error {
    case let .web(web):
        switch web {
        case .notPublic: return uiString("mcp_not_public", table: .connectors)
        case .insecure, .credentials, .invalidURL: return uiString("mcp_insecure", table: .connectors)
        case .certificate: return uiString("mcp_certificate", table: .connectors)
        case let .status(code): return uiString("mcp_status", table: .connectors, code)
        default: return uiString("mcp_unreachable", table: .connectors)
        }
    case .unauthorized: return uiString("mcp_unauthorized", table: .connectors)
    case let .version(version): return uiString("mcp_version", table: .connectors, String(version.prefix(32)))
    case let .server(code, _): return uiString("mcp_server_error", table: .connectors, code)
    case .malformed: return uiString("mcp_malformed", table: .connectors)
    case .key: return uiString("mcp_key_failed", table: .connectors)
    }
}
