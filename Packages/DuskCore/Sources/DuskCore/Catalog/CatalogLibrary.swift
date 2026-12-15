// Where skills and agents come from: the ones the app ships (read-only, in the package's
// resources) and the user's own under Application Support/rules (decision D8: outside the
// workspace the shell works in, not shown in Files). Read from disk, briefly cached, so a
// change applies at once and nothing is kept elsewhere (the original's catalog/nodes).
import Foundation
import os

/// A skill or agent as the settings pages and the tools see it.
public struct CatalogEntry: Sendable, Equatable, Identifiable {
    public let kind: CatalogNode.Kind
    public let name: String
    /// Shipped with the app: switched, never edited or deleted.
    public let builtIn: Bool
    /// The node; nil when its file cannot be read as one (`problem` says why).
    public let node: CatalogNode?
    /// The `dusk.node_…` diagnostic of a node that cannot be read.
    public let problem: String?
    /// SHA-256 of the node file as it is now; nil for built-in nodes and unreadable files.
    public let fingerprint: String?

    public var id: String { CatalogNode.id(kind, name) }

    /// Whether the node is on under `settings`.
    public func isOn(_ settings: CatalogSettings) -> Bool {
        node != nil && settings.isOn(id, builtIn: builtIn, fingerprint: fingerprint)
    }

    /// The user's node was approved, and its file changed since by something else than the
    /// app: it stays off until the user switches it on again.
    public func changedOutside(_ settings: CatalogSettings) -> Bool {
        !builtIn && settings.approved[id].map { $0 != fingerprint } ?? false
    }
}

public final class CatalogLibrary: Sendable {
    /// The folder with the shipped `skills/` and `agents/`; nil ships none.
    public let builtIn: URL?
    /// The folder with the user's `skills/` and `agents/`.
    public let user: URL
    private let cache = OSAllocatedUnfairLock<[CatalogNode.Kind: (read: ContinuousClock.Instant, entries: [CatalogEntry])]>(
        initialState: [:])

    /// Several tool descriptions read the catalog in one step; so soon after, the folders hold the same.
    private static let ttl: Duration = .seconds(5)
    /// The most nodes of each kind read from one folder.
    static let maxNodes = 200
    /// The most agents of the user's, imported or written in the app.
    public static let maxUserAgents = 50

    public init(builtIn: URL? = CatalogLibrary.bundled, user: URL) {
        self.builtIn = builtIn
        self.user = user
    }

    /// The nodes the app ships: `Catalog/BuiltIn` in the package's resources.
    public static var bundled: URL? { Bundle.module.url(forResource: "BuiltIn", withExtension: nil) }

    /// Every node of `kind`, readable or not: the built-in ones first (`general` first of
    /// the agents), then the user's by name. A user's folder with a built-in node's name (or `general`) is never used.
    public func entries(_ kind: CatalogNode.Kind) -> [CatalogEntry] {
        let now = ContinuousClock.now
        if let cached = cache.withLock({ $0[kind] }), now - cached.read < Self.ttl { return cached.entries }
        let shipped = builtIn.map { root in NodeFolder.names(root, kind, limit: Self.maxNodes).map { read(root, kind, $0, builtIn: true) } } ?? []
        let reserved = Set(shipped.map(\.name) + (kind == .agent ? [CatalogNode.generalAgent] : []))
        let own = NodeFolder.names(user, kind, limit: Self.maxNodes).filter { !reserved.contains($0) }
            .map { read(user, kind, $0, builtIn: false) }
        let entries = (kind == .agent ? [Self.general] : []) + shipped + own
        cache.withLock { $0[kind] = (now, entries) }
        return entries
    }

    /// The built-in `general` agent: no file, the master prompt and the chat's tools.
    static let general = CatalogEntry(
        kind: .agent, name: AgentBrief.general, builtIn: true,
        node: CatalogNode(kind: .agent, name: AgentBrief.general, description: AgentBrief.generalDescription, entry: true,
                          links: [], tools: nil, skills: [], source: nil, tags: [], body: ""),
        problem: nil, fingerprint: nil)

    public func entry(_ kind: CatalogNode.Kind, _ name: String) -> CatalogEntry? {
        entries(kind).first { $0.name == name }
    }

    /// The nodes of `kind` that are on.
    public func enabled(_ kind: CatalogNode.Kind, _ settings: CatalogSettings) -> [CatalogNode] {
        entries(kind).filter { $0.isOn(settings) }.compactMap(\.node)
    }

    /// Forget what was read, after a change made here.
    public func invalidate() {
        cache.withLock { $0.removeAll() }
    }

    // MARK: One node

    /// The node file's text as it is now, to show or edit.
    public func text(_ kind: CatalogNode.Kind, _ name: String) throws -> String {
        let entry = try known(kind, name)
        let data = try NodeFolder.readNode(root(entry), kind, name)
        guard let text = String(data: data, encoding: .utf8) else { throw DuskError.nodeNotText }
        return text
    }

    /// The other files of the node's folder.
    public func files(_ kind: CatalogNode.Kind, _ name: String) -> [String] {
        guard let entry = entry(kind, name) else { return [] }
        return NodeFolder.files(root(entry), kind, name)
    }

    /// The text of one of those files.
    public func file(_ kind: CatalogNode.Kind, _ name: String, path: String) throws -> String {
        try NodeFolder.readText(root(try known(kind, name)), kind, name, path: path)
    }

    // MARK: Changes to the user's nodes

    /// Install a checked bundle. Returns the fingerprint of its node file.
    /// `dusk.node_taken` for a name in use, built-in ones included.
    public func install(_ bundle: NodeBundle) throws -> String {
        let kind = bundle.node.kind
        guard entry(kind, bundle.node.name) == nil, !(kind == .agent && bundle.node.name == CatalogNode.generalAgent) else {
            throw DuskError.nodeTaken
        }
        let own = entries(kind).filter { !$0.builtIn }.count
        guard own < Self.maxNodes else { throw DuskError.nodeTooManyFiles }
        guard kind != .agent || own < Self.maxUserAgents else { throw DuskError.agentLimit }
        defer { invalidate() }
        try NodeFolder.install(bundle, under: user)
        return CatalogSettings.fingerprint(bundle.files[kind.file] ?? Data())
    }

    /// Replace the user's node file with `text` once it reads as the same node. Returns its
    /// fingerprint.
    public func save(_ kind: CatalogNode.Kind, _ name: String, text: String) throws -> String {
        guard !(try known(kind, name)).builtIn else { throw DuskError.nodeBuiltIn }
        _ = try CatalogNode.parse(text, kind: kind, name: name)
        defer { invalidate() }
        try NodeFolder.save(text, user, kind, name)
        return CatalogSettings.fingerprint(Data(text.utf8))
    }

    /// Remove the user's node and its folder.
    public func delete(_ kind: CatalogNode.Kind, _ name: String) throws {
        guard !(try known(kind, name)).builtIn else { throw DuskError.nodeBuiltIn }
        defer { invalidate() }
        try NodeFolder.remove(user, kind, name)
    }

    // MARK: Helpers

    private func known(_ kind: CatalogNode.Kind, _ name: String) throws -> CatalogEntry {
        guard let entry = entry(kind, name) else { throw DuskError.nodeMissing }
        return entry
    }

    private func root(_ entry: CatalogEntry) -> URL {
        entry.builtIn ? builtIn ?? user : user
    }

    private func read(_ root: URL, _ kind: CatalogNode.Kind, _ name: String, builtIn: Bool) -> CatalogEntry {
        do {
            let data = try NodeFolder.readNode(root, kind, name)
            guard let text = String(data: data, encoding: .utf8) else { throw DuskError.nodeNotText }
            let node = try CatalogNode.parse(text, kind: kind, name: name)
            return CatalogEntry(kind: kind, name: name, builtIn: builtIn, node: node, problem: nil,
                                fingerprint: builtIn ? nil : CatalogSettings.fingerprint(data))
        } catch {
            return CatalogEntry(kind: kind, name: name, builtIn: builtIn, node: nil,
                                problem: (error as? DuskError)?.code ?? DuskError.nodeMissing.code, fingerprint: nil)
        }
    }
}
