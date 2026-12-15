// Skills and agents (Settings › Agent › Skills and Agents): list, switch, view, edit,
// import and delete, and the user's own agents written in a form. These are the only ways `Settings.catalog` changes; `.configure`
// keeps the stored record. Each change to a user's node records its fingerprint, so a node
// file changed by anything but these methods stays off (`CatalogSettings`).
import Foundation

/// A node as the settings pages show it.
public struct CatalogItem: Sendable, Equatable, Identifiable {
    public let entry: CatalogEntry
    public let on: Bool
    /// The user's node changed outside the app since it was approved.
    public let changed: Bool

    public var id: String { entry.id }
}

/// A node's file and the other files of its folder, to show.
public struct CatalogText: Sendable, Equatable {
    public let text: String
    public let files: [String]
}

extension Engine {
    /// Every node of `kind` with its switch.
    public func catalogItems(_ kind: CatalogNode.Kind) throws -> [CatalogItem] {
        guard let store else { throw DuskError.notOpen }
        let settings = try store.settings().catalog
        return (dependencies.catalog?.entries(kind) ?? []).map {
            CatalogItem(entry: $0, on: $0.isOn(settings), changed: $0.changedOutside(settings))
        }
    }

    /// The node file and folder of `name`.
    /// `general` has no file: its text is the master system prompt.
    public func catalogText(_ kind: CatalogNode.Kind, name: String) throws -> CatalogText {
        let library = try catalogLibrary()
        if kind == .agent, name == AgentBrief.general, let store {
            return CatalogText(text: try store.settings().prompt, files: [])
        }
        return CatalogText(text: try library.text(kind, name), files: library.files(kind, name))
    }

    /// Switch a node on or off. Switching the user's node on approves its file as it is now;
    /// one that cannot be read stays off.
    public func setCatalogNode(_ kind: CatalogNode.Kind, name: String, on: Bool) throws {
        let library = try catalogLibrary()
        library.invalidate()
        guard let entry = library.entry(kind, name) else { throw DuskError.nodeMissing }
        try changeCatalog { catalog in
            if entry.builtIn {
                catalog.off.removeAll { $0 == entry.id }
                if !on { catalog.off.append(entry.id) }
            } else if on {
                guard entry.node != nil, let fingerprint = entry.fingerprint else {
                    throw DuskError(entry.problem ?? DuskError.nodeMissing.code)
                }
                catalog.approved[entry.id] = fingerprint
            } else {
                catalog.approved[entry.id] = nil
            }
        }
    }

    /// Replace the user's node file with `text` (checked as the same node) and keep it on.
    public func saveCatalogNode(_ kind: CatalogNode.Kind, name: String, text: String) throws {
        let library = try catalogLibrary()
        let fingerprint = try library.save(kind, name, text: text)
        try changeCatalog { $0.approved[CatalogNode.id(kind, name)] = fingerprint }
    }

    /// Install a node picked in Files (a folder or a .zip) and switch it on. The caller holds
    /// the security-scoped access to `url`. Returns the node's name.
    @discardableResult
    public func importCatalogNode(_ kind: CatalogNode.Kind, from url: URL) throws -> String {
        let library = try catalogLibrary()
        let bundle = url.pathExtension.lowercased() == "zip"
            ? try NodeBundle.read(zip: url, kind: kind) : try NodeBundle.read(folder: url, kind: kind)
        let fingerprint = try library.install(bundle)
        try changeCatalog { $0.approved[bundle.node.id] = fingerprint }
        return bundle.node.name
    }

    /// Remove the user's node and its folder.
    public func deleteCatalogNode(_ kind: CatalogNode.Kind, name: String) throws {
        let library = try catalogLibrary()
        try library.delete(kind, name)
        try changeCatalog { $0.approved[CatalogNode.id(kind, name)] = nil }
    }

    // MARK: The user's agents

    /// The tools the agent form offers (`AgentDraft.offered`).
    public func agentToolNames() -> [String] {
        AgentDraft.offered(dependencies.tools)
    }

    /// Write a new agent of the user's and switch it on. `dusk.node_taken` for a name in
    /// use, a built-in one's included; `dusk.agent_limit` past `CatalogLibrary.maxUserAgents`.
    public func createAgent(_ draft: AgentDraft) throws {
        let library = try catalogLibrary()
        try draft.validate()
        let bundle = try NodeBundle(kind: .agent, entries: [(CatalogNode.Kind.agent.file, Data(draft.markdown.utf8))],
                                    hint: draft.name)
        let fingerprint = try library.install(bundle)
        try changeCatalog { $0.approved[bundle.node.id] = fingerprint }
    }

    /// Replace the user's agent `draft.name` with the draft and keep it on, approved as
    /// written now; front matter keys the form does not know stay as they were in the file.
    /// `dusk.node_built_in` for a built-in agent.
    public func updateAgent(_ draft: AgentDraft) throws {
        try draft.validate()
        var draft = draft
        if let text = try? catalogLibrary().text(.agent, draft.name) {
            draft.kept = FrontMatter.lines(of: text, besides: AgentDraft.keys)
        }
        try saveCatalogNode(.agent, name: draft.name, text: draft.markdown)
    }

    private func catalogLibrary() throws -> CatalogLibrary {
        guard store != nil else { throw DuskError.notOpen }
        guard let library = dependencies.catalog else { throw DuskError.unavailable }
        return library
    }

    private func changeCatalog(_ change: (inout CatalogSettings) throws -> Void) throws {
        guard let store else { throw DuskError.notOpen }
        var settings = try store.settings()
        try change(&settings.catalog)
        try settings.catalog.validate()
        try store.configure(settings)
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: nil) { broadcast(.snapshot(snapshot)) }
    }
}
