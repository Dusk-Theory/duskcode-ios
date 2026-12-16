// The one path resolver of the file tools: a path the model wrote becomes a file inside the
// chat's project folder or session folder, or a refusal. Paths are untrusted input; the
// shell and the Files app can write the workspace, so every component is checked with
// lstat and no symlink is ever followed (CWE-22, CWE-59, CWE-73). In Full access the user
// lets the agent reach the whole app container instead: links are followed and `..` is
// allowed, and only the resolved path must stay inside the container.
import Foundation

/// The folders a chat's file tools may touch: the project folder and the chat's session
/// folder. Relative paths start in the first (the primary) root.
public struct FileScope: Sendable, Equatable {
    public struct Root: Sendable, Equatable {
        /// How the model names this root in a relative path: "" for the primary root, else
        /// the session folder as the system prompt names it (`chats/15_12_2026`).
        public let prefix: String
        /// The folder's real path (realpath), without a trailing slash.
        public let path: String
        /// The same folder as the app built it before resolving system links (on iOS
        /// /var is a link to /private/var); absolute paths may use either.
        public let alias: String
    }

    /// What a resolved path is for.
    public enum Intent: Sendable {
        /// An existing regular file to read or edit.
        case file
        /// An existing folder to list or search.
        case folder
        /// A file to write: it may be missing, and so may the folders on its way.
        case create
    }

    /// A path inside the scope.
    public struct Target: Sendable, Equatable {
        public let url: URL
        /// The path as the user and the model see it: relative to the primary root, or
        /// starting with the session folder's prefix.
        public let display: String
        public let exists: Bool
        public let root: Root
    }

    /// The most bytes and components of a path the model may write.
    public static let maxPathBytes = 1024
    public static let maxComponents = 64

    public let roots: [Root]
    /// The chat's session folder (its real path), where `display_image` keeps cards; nil
    /// when the chat has none.
    public let chatFolder: URL?
    /// The app's container in Full access: any path inside it resolves. nil keeps the
    /// tools in `roots`.
    public let sandbox: Root?

    /// Full access: paths anywhere in the app's container.
    public var isFull: Bool { sandbox != nil }

    init(roots: [Root], chatFolder: URL? = nil, sandbox: Root? = nil) {
        self.roots = roots
        self.chatFolder = chatFolder
        self.sandbox = sandbox
    }

    /// The scope of a chat: `project` is the project path relative to `workspace`, `folder`
    /// the session folder (`chats/<name>` relative to the workspace for a saved chat, an
    /// absolute path for a temporary one). A folder that is missing or reached through a
    /// link is left out; nil when nothing is left. With `sandbox` (Full access) relative
    /// paths of a chat without either start in the workspace.
    public init?(workspace: URL, project: String?, folder: String?, sandbox: URL? = nil) {
        var roots: [Root] = []
        var chatFolder: URL?
        if let project, !project.isEmpty, let url = Self.folder(project, in: workspace) {
            roots.append(Self.root(url, prefix: ""))
        }
        if let folder, !folder.isEmpty {
            let url = folder.hasPrefix("/") ? URL(filePath: folder, directoryHint: .isDirectory) : Self.folder(folder, in: workspace)
            if let url, Self.kind(url) == .directory {
                let root = Self.root(url, prefix: roots.isEmpty ? "" : (folder.hasPrefix("/") ? "" : folder))
                roots.append(root)
                if !root.path.isEmpty { chatFolder = URL(filePath: root.path, directoryHint: .isDirectory) }
            }
        }
        let container = sandbox.map { Self.root($0, prefix: "") }.flatMap { $0.path.isEmpty ? nil : $0 }
        if roots.isEmpty, container != nil, Self.kind(workspace) == .directory {
            roots.append(Self.root(workspace, prefix: ""))
        }
        guard !roots.isEmpty, roots.allSatisfy({ !$0.path.isEmpty }) else { return nil }
        self.roots = roots
        self.chatFolder = chatFolder
        self.sandbox = container
    }

    private static func root(_ url: URL, prefix: String) -> Root {
        let alias = trimmed(url.path(percentEncoded: false))
        return Root(prefix: prefix, path: real(alias) ?? "", alias: alias)
    }

    // MARK: Resolving

    /// Resolve `raw` for `intent`; `writing` marks an edit of an existing file (`.create`
    /// always writes). Throws `ToolFailure` with words for the model: a path outside the
    /// scope, with "..", through a link, of the wrong kind, anything in an `.ssh` folder, or a
    /// write to a protected name (`.env*`, `.git`) or to the app's database. In Full access
    /// only a path outside the container, of the wrong kind or a write to the database is.
    public func resolve(_ raw: String, for intent: Intent, writing: Bool = false) throws -> Target {
        try Self.checkText(raw)
        if let sandbox { return try resolveAnywhere(raw, in: sandbox, for: intent, writing: writing) }
        let (root, rest) = try locate(raw)
        var parts: [String] = []
        for part in rest.split(separator: "/", omittingEmptySubsequences: true).map(String.init) where part != "." {
            guard part != ".." else { throw ToolFailure("paths may not contain \"..\"; name the file from the project folder") }
            parts.append(part)
        }
        guard parts.count <= Self.maxComponents else { throw ToolFailure("the path is too deep") }
        if parts.contains(where: Self.isAppData) { throw ToolFailure("the app's own database is not available to tools") }
        if (root.path.split(separator: "/").map(String.init) + parts).contains(where: Self.isSSH) {
            throw ToolFailure("reading or changing an .ssh folder is not allowed: it holds SSH keys and the hosts ssh trusts")
        }
        let relative = parts.joined(separator: "/")
        let display = root.prefix.isEmpty ? relative : (relative.isEmpty ? root.prefix : root.prefix + "/" + relative)
        let shown = display.isEmpty ? "." : display
        guard !parts.isEmpty || intent == .folder else { throw ToolFailure("\(shown) is a folder; name a file in it") }
        if intent == .create || writing {
            if let secret = parts.first(where: Self.isProtected) {
                throw ToolFailure("writing to \(secret) is not allowed: it may hold secrets or run code")
            }
        }
        var url = URL(filePath: root.path, directoryHint: .isDirectory)
        var existing = url
        var exists = true
        for (index, part) in parts.enumerated() {
            let last = index == parts.count - 1
            url = url.appending(path: part, directoryHint: .notDirectory)
            guard exists else { continue }
            switch Self.kind(url) {
            case .link:
                throw ToolFailure("\(shown) goes through a symbolic link; links are not followed")
            case .missing:
                guard intent == .create else { throw ToolFailure("\(shown) does not exist") }
                exists = false
            case .directory:
                if last, intent != .folder { throw ToolFailure("\(shown) is a folder, not a file") }
                existing = url
            case .file:
                guard last else { throw ToolFailure("\(shown) does not exist: a part of it is a file") }
                guard intent != .folder else { throw ToolFailure("\(shown) is a file, not a folder") }
            case .other:
                throw ToolFailure("\(shown) is not a regular file")
            }
        }
        // Belt and braces: whatever exists of the path must resolve inside its root.
        let check = exists ? url : existing
        guard let real = Self.real(check.path(percentEncoded: false)), real == root.path || real.hasPrefix(root.path + "/") else {
            throw ToolFailure("\(shown) is outside the project and the chat's folder")
        }
        return Target(url: url, display: shown, exists: exists, root: root)
    }

    /// Full access: `raw` (absolute, or relative as in `locate`) with links followed and
    /// `..` applied to the real folder it follows, as `cd -P` does; the result must be the
    /// container or inside it. The database and anything in the container's Library folder
    /// are never written.
    private func resolveAnywhere(_ raw: String, in sandbox: Root, for intent: Intent, writing: Bool) throws -> Target {
        let start: String
        let rest: String
        if raw.hasPrefix("/") {
            (start, rest) = ("/", raw)
        } else {
            let (root, relative) = try locate(raw)
            (start, rest) = (root.path, relative)
        }
        let parts = rest.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count <= Self.maxComponents else { throw ToolFailure("the path is too deep") }
        var path = start
        var missing: [String] = []
        for part in parts where part != "." {
            // `path` is real, so its parent is too.
            if missing.isEmpty, part == ".." {
                path = (path as NSString).deletingLastPathComponent
                continue
            }
            let next = Self.join(path, part)
            if missing.isEmpty, Self.kind(URL(filePath: next)) != .missing {
                guard let real = Self.real(next) else { throw ToolFailure("\(raw.prefix(200)) goes through a broken link") }
                path = real
            } else {
                guard part != ".." else { throw ToolFailure("\(raw.prefix(200)) does not exist") }
                missing.append(part)
            }
        }
        let full = missing.reduce(path) { Self.join($0, $1) }
        guard full == sandbox.path || full.hasPrefix(sandbox.path + "/") else {
            throw ToolFailure("\(String(raw.prefix(200))) is outside the app's sandbox")
        }
        let shown = display(full)
        if intent == .create || writing {
            if full.split(separator: "/").map(String.init).contains(where: Self.isAppData) {
                throw ToolFailure("the app's own database cannot be written: changing it while the app runs would break it")
            }
            // The app's settings, saved prompts and rules live in Library: a write there
            // would change every chat, so the tools only read it.
            let library = Self.join(sandbox.path, "Library").lowercased()
            let lowered = full.lowercased()
            if lowered == library || lowered.hasPrefix(library + "/") {
                throw ToolFailure("\(shown) is in the app's Library folder, which the tools can read but not change")
            }
        }
        let exists = missing.isEmpty
        let url = URL(filePath: full, directoryHint: .notDirectory)
        if exists {
            switch Self.kind(url) {
            case .directory:
                guard intent == .folder else { throw ToolFailure("\(shown) is a folder, not a file") }
            case .file:
                guard intent != .folder else { throw ToolFailure("\(shown) is a file, not a folder") }
            default:
                throw ToolFailure("\(shown) is not a regular file")
            }
        } else {
            guard intent == .create else { throw ToolFailure("\(shown) does not exist") }
        }
        let root = roots.first { full == $0.path || full.hasPrefix($0.path + "/") } ?? sandbox
        return Target(url: url, display: shown, exists: exists, root: root)
    }

    /// How a resolved path is shown: relative to the scope's root that holds it, else whole.
    private func display(_ path: String) -> String {
        for root in roots where path == root.path || path.hasPrefix(root.path + "/") {
            let relative = String(path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if root.prefix.isEmpty { return relative.isEmpty ? "." : relative }
            return relative.isEmpty ? root.prefix : root.prefix + "/" + relative
        }
        return path
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    /// Make the missing folders on the way to `target` (mode 0700), each checked again so
    /// a link put there meanwhile is refused.
    public func makeFolders(to target: Target) throws {
        var url = URL(filePath: target.root.path, directoryHint: .isDirectory)
        let rest = target.url.path(percentEncoded: false).dropFirst(target.root.path.count)
        let parts = rest.split(separator: "/").map(String.init)
        for part in parts.dropLast() {
            url = url.appending(path: part, directoryHint: .notDirectory)
            switch Self.kind(url) {
            case .directory: continue
            case .missing:
                guard mkdir(url.path(percentEncoded: false), 0o700) == 0 || Self.kind(url) == .directory else {
                    throw ToolFailure("could not make the folder for \(target.display)")
                }
            default:
                throw ToolFailure("\(target.display) goes through something that is not a folder")
            }
        }
    }

    /// The root a path names and the rest of it.
    private func locate(_ raw: String) throws -> (Root, String) {
        if raw.hasPrefix("/") {
            let path = Self.trimmed(raw)
            for root in roots {
                for base in [root.path, root.alias] where path == base || path.hasPrefix(base + "/") {
                    return (root, String(path.dropFirst(base.count)))
                }
            }
            throw ToolFailure("\(String(raw.prefix(200))) is outside the project and the chat's folder; use a path relative to the project")
        }
        for root in roots.dropFirst() where !root.prefix.isEmpty {
            if raw == root.prefix || raw.hasPrefix(root.prefix + "/") { return (root, String(raw.dropFirst(root.prefix.count))) }
        }
        return (roots[0], raw)
    }

    // MARK: Names

    /// One line of plain text: no control or invisible direction characters, capped.
    static func checkText(_ raw: String) throws {
        guard !raw.isBlank else { throw ToolFailure("the path is empty") }
        guard raw.utf8.count <= maxPathBytes else { throw ToolFailure("the path is longer than \(maxPathBytes) bytes") }
        let hidden: [ClosedRange<UInt32>] = [0x202A...0x202E, 0x2066...0x2069, 0x200B...0x200F, 0xFEFF...0xFEFF]
        let bad = raw.unicodeScalars.contains { scalar in
            scalar.properties.generalCategory == .control || hidden.contains { $0.contains(scalar.value) }
        }
        guard !bad else { throw ToolFailure("the path contains control or invisible characters") }
    }

    /// Names a write may not touch: env files, SSH keys, git internals (hooks run code).
    static func isProtected(_ part: String) -> Bool {
        let name = part.lowercased()
        return name.hasPrefix(".env") || isSSH(name) || name == ".git"
    }

    /// An `.ssh` folder, in any case: its private keys must never reach the model, and its
    /// config and known_hosts decide which hosts ssh trusts. No tool reads, lists, searches
    /// or writes it; the user works with it at the terminal.
    static func isSSH(_ part: String) -> Bool {
        part.lowercased() == ".ssh"
    }

    static func isAppData(_ part: String) -> Bool {
        part.lowercased().hasPrefix("dusk.db")
    }

    // MARK: File system

    enum Kind { case missing, directory, file, link, other }

    /// What is at `url`, without following a link.
    static func kind(_ url: URL) -> Kind {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else { return .missing }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: return .directory
        case S_IFREG: return .file
        case S_IFLNK: return .link
        default: return .other
        }
    }

    /// Walk into `relative` under `workspace` one component at a time; nil when a part is
    /// missing, a link or not a folder.
    static func folder(_ relative: String, in workspace: URL) -> URL? {
        var url = workspace
        for part in relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init) {
            guard !part.isEmpty, part != ".", part != ".." else { return nil }
            url = url.appending(path: part, directoryHint: .notDirectory)
            guard kind(url) == .directory else { return nil }
        }
        return url
    }

    static func real(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return trimmed(String(cString: resolved))
    }

    private static func trimmed(_ path: String) -> String {
        var path = Substring(path)
        while path.count > 1, path.hasSuffix("/") { path = path.dropLast() }
        return String(path)
    }
}
