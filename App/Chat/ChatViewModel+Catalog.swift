// Settings › Agent › Skills and Agents: the engine's catalog methods. The engine sends the
// new snapshot itself, so these bypass the request queue.
import DuskCore
import Foundation

extension ChatViewModel {
    func catalogItems(_ kind: CatalogNode.Kind) async throws -> [CatalogItem] {
        try await engine.catalogItems(kind)
    }

    func catalogText(_ kind: CatalogNode.Kind, name: String) async throws -> CatalogText {
        try await engine.catalogText(kind, name: name)
    }

    func setCatalogNode(_ kind: CatalogNode.Kind, name: String, on: Bool) async throws {
        try await engine.setCatalogNode(kind, name: name, on: on)
    }

    func saveCatalogNode(_ kind: CatalogNode.Kind, name: String, text: String) async throws {
        try await engine.saveCatalogNode(kind, name: name, text: text)
    }

    func deleteCatalogNode(_ kind: CatalogNode.Kind, name: String) async throws {
        try await engine.deleteCatalogNode(kind, name: name)
    }

    /// The tools the agent form offers.
    func agentToolNames() async -> [String] {
        await engine.agentToolNames()
    }

    /// Write a new agent of the user's, or replace one, from the agent form.
    func saveAgent(_ draft: AgentDraft, new: Bool) async throws {
        if new { try await engine.createAgent(draft) } else { try await engine.updateAgent(draft) }
    }

    /// Install a folder or .zip picked in Files; the picker's URL is security-scoped.
    func importCatalogNode(_ kind: CatalogNode.Kind, from url: URL) async throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try await engine.importCatalogNode(kind, from: url)
    }
}
