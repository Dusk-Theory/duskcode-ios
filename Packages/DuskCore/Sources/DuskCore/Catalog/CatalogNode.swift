// Skills and agents, read the same way (the original's catalog/nodes/graph.rs). A folder
// with a SKILL.md is a skill, one with an AGENT.md an agent; the folder's name is the
// node's name. The file's front matter says what the node is, its body is what the model
// reads: a skill's instructions, an agent's system prompt.
//
// ```markdown
// ---
// name: systematic-debugging          # optional; must equal the folder's name
// description: Find the root cause before changing code.
// entry: true                         # listed to the model first; true when left out
// links: [test-driven-development]    # nodes this one leads to
// tools: [read_file, search_files]    # agents only: the tools it may use; all when left out
// skills: [systematic-debugging]      # agents only: skills its prompt points it to
// source: Duskcode                    # where a node not written here comes from
// tags: [debugging]                   # short words shown beside the name
// license: MIT                        # any other key is allowed and ignored
// ---
// Steps the agent follows...
// ```
import Foundation

public struct CatalogNode: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case skill
        case agent

        /// The node file in the folder.
        public var file: String { self == .skill ? "SKILL.md" : "AGENT.md" }
        /// The folder of this kind under a catalog root.
        public var folder: String { self == .skill ? "skills" : "agents" }
    }

    public let kind: Kind
    /// The folder's name: `[a-z0-9][a-z0-9_-]{0,63}`.
    public let name: String
    /// One line, as the model reads it in a list.
    public let description: String
    /// Offered to the model first.
    public let entry: Bool
    /// Nodes this one leads to (other packs' `pack/name` links are left out).
    public let links: [String]
    /// For an agent, the tools it may use (`run_command` read as `terminal`); nil gives it
    /// every tool the asking chat has.
    public let tools: [String]?
    /// For an agent, the skills its prompt points it to.
    public let skills: [String]
    /// The company or project the node comes from.
    public let source: String?
    /// Short words shown beside the name.
    public let tags: [String]
    /// What the model reads: a skill's instructions, an agent's system prompt.
    public let body: String

    public var id: String { Self.id(kind, name) }

    /// The built-in agent asked when none is named: the chat's own master prompt and every
    /// tool the chat has. It has no file; no folder may take its name.
    public static let generalAgent = "general"

    public static func id(_ kind: Kind, _ name: String) -> String { kind.rawValue + "/" + name }

    /// The most bytes of a node file.
    public static let maxFileBytes = 256 * 1024
    static let maxDescription = 1024
    static let maxTags = 6
    static let maxTag = 24
    static let maxSource = 80

    /// A node name: 1 to 64 of a-z, 0-9, `-` and `_`, starting with a letter or digit.
    public static func validName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.unicodeScalars.count <= 64,
              CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains(first) else { return false }
        return name.unicodeScalars.allSatisfy(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_").contains)
    }

    /// The node `name` of `kind` from its file's text. Throws a `dusk.node_…` diagnostic.
    public static func parse(_ text: String, kind: Kind, name: String) throws -> CatalogNode {
        guard validName(name) else { throw DuskError.nodeName }
        guard text.utf8.count <= maxFileBytes else { throw DuskError.nodeTooLarge }
        let front = try FrontMatter(text)
        if let declared = try front.text("name"), declared != name { throw DuskError.nodeInvalid }
        let description = (try front.text("description") ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !description.isEmpty, description.count <= maxDescription else { throw DuskError.nodeInvalid }
        guard !front.body.isBlank else { throw DuskError.nodeEmpty }
        let source = try front.text("source").map { String($0.prefix(maxSource)) }.flatMap { $0.isBlank ? nil : $0 }
        return CatalogNode(
            kind: kind, name: name, description: description,
            entry: try front.flag("entry") ?? true,
            links: try names(front.list("links")),
            tools: kind == .agent ? try front.list("tools").map(tools) : nil,
            skills: kind == .agent ? try names(front.list("skills")) : [],
            source: source,
            tags: try (front.list("tags") ?? []).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.prefix(maxTags).map { String($0.prefix(maxTag)) },
            body: front.body
        )
    }

    /// Valid node names, in order, once each; anything else (another pack's `pack/name`)
    /// is left out, as a link to a node that is not installed is skipped.
    private static func names(_ items: [String]?) -> [String] {
        var seen = Set<String>()
        return (items ?? []).filter { validName($0) && seen.insert($0).inserted }
    }

    /// Tool names as the model sees them here: the original's `run_command` is `terminal`;
    /// names that cannot be a tool are left out.
    private static func tools(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.map { $0 == "run_command" ? TerminalTool.name : $0 }
            .filter { isToolName($0) && seen.insert($0).inserted }
    }

    static func isToolName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(first), name.utf8.count <= 64
        else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) && !CharacterSet.uppercaseLetters.contains($0) || $0 == "_") }
    }
}
