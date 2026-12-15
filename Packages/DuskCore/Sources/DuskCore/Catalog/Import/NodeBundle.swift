// A skill or agent picked in Files, checked before anything is written: a folder or a .zip
// holding one SKILL.md (AGENT.md) at its top, alone or in one folder. Everything about it
// is untrusted, so it is bounded, its paths are checked part by part and nothing in it runs.
import Foundation

/// One node's files, checked and read into memory, ready to install.
public struct NodeBundle: Sendable, Equatable {
    public let node: CatalogNode
    /// The folder's files by relative path (`SKILL.md`, `references/api.md`), the node file
    /// among them.
    public let files: [String: Data]

    /// The most bytes of all files of one node.
    public static let maxBytes = 2 * 1024 * 1024
    /// The most files of one node.
    public static let maxFiles = 200
    /// The deepest a file may sit below the node's folder.
    static let maxDepth = 8

    /// Check `entries` (relative paths and contents) as the node of `kind`. Hidden files
    /// and the `__MACOSX` folder of Finder's archives are left out; a path that could leave
    /// the folder is refused. Files may sit at the top or in one folder, whose name is the
    /// node's unless the front matter names it. `hint` names a node whose files sit at the
    /// top (the folder picked in Files).
    public init(kind: CatalogNode.Kind, entries: [(path: String, data: Data)], hint: String? = nil) throws {
        var files: [String: Data] = [:]
        for (path, data) in entries {
            let parts = try Self.parts(path)
            if parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) { continue }
            guard files.updateValue(data, forKey: parts.joined(separator: "/")) == nil else { throw DuskError.nodePath }
        }
        var folder = hint
        if files[kind.file] == nil {
            let tops = Set(files.keys.map { String($0.prefix { $0 != "/" }) })
            guard tops.count == 1, let top = tops.first, files[top + "/" + kind.file] != nil else {
                throw DuskError.nodeMissing
            }
            folder = top
            files = Dictionary(uniqueKeysWithValues: files.map { (String($0.key.dropFirst(top.count + 1)), $0.value) })
        }
        guard files.count <= Self.maxFiles else { throw DuskError.nodeTooManyFiles }
        guard files.values.reduce(0, { $0 + $1.count }) <= Self.maxBytes else { throw DuskError.nodeTooLarge }
        guard files.keys.allSatisfy({ $0.split(separator: "/").count <= Self.maxDepth + 1 }) else { throw DuskError.nodePath }
        for (path, data) in files where path.lowercased().hasSuffix(".md") {
            guard String(data: data, encoding: .utf8) != nil else { throw DuskError.nodeNotText }
        }
        guard let data = files[kind.file], let text = String(data: data, encoding: .utf8) else { throw DuskError.nodeNotText }
        let declared = (try? FrontMatter(text)).flatMap { try? $0.text("name") }
        guard let name = declared ?? folder.map({ $0.lowercased() }) else { throw DuskError.nodeName }
        node = try CatalogNode.parse(text, kind: kind, name: name)
        self.files = files
    }

    /// The parts of a relative path. `dusk.node_path` for an absolute path, `.`, `..`, an
    /// empty part, a backslash, a control character or an overlong name.
    static func parts(_ path: String) throws -> [String] {
        guard !path.isEmpty, !path.hasPrefix("/"), path.utf8.count <= 1024, !path.contains("\\") else {
            throw DuskError.nodePath
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        // A folder entry ("refs/") ends with an empty part; any other empty part is refused.
        let names = parts.last == "" ? Array(parts.dropLast()) : parts
        guard !names.isEmpty, names.allSatisfy({ name in
            !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255
                && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }) else { throw DuskError.nodePath }
        return names
    }

    // MARK: Sources

    /// The bundle of a folder picked in Files. Links and special files are refused, never
    /// followed; sizes are checked before anything is read.
    public static func read(folder: URL, kind: CatalogNode.Kind) throws -> NodeBundle {
        var entries: [(path: String, data: Data)] = []
        var total = 0
        var pending: [(URL, String, Int)] = [(folder, "", 0)]
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        while let (url, prefix, depth) = pending.popLast() {
            let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
            for child in children {
                let name = child.lastPathComponent
                if name.hasPrefix(".") || name == "__MACOSX" { continue }
                let values = try child.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true else { throw DuskError.nodeLink }
                let path = prefix + name
                if values.isDirectory == true {
                    guard depth < maxDepth else { throw DuskError.nodePath }
                    pending.append((child, path + "/", depth + 1))
                    continue
                }
                guard values.isRegularFile == true else { throw DuskError.nodeLink }
                total += values.fileSize ?? .max / 2
                guard entries.count < maxFiles else { throw DuskError.nodeTooManyFiles }
                guard total <= maxBytes else { throw DuskError.nodeTooLarge }
                entries.append((path, try NodeFolder.readRegular(child, limit: maxBytes)))
            }
        }
        return try NodeBundle(kind: kind, entries: entries, hint: folder.lastPathComponent.lowercased())
    }

    /// The bundle of a .zip picked in Files.
    public static func read(zip: URL, kind: CatalogNode.Kind) throws -> NodeBundle {
        let data = try NodeFolder.readRegular(zip, limit: ZipArchive.maxArchiveBytes)
        let entries = try ZipArchive.entries(data, maxFiles: maxFiles, maxBytes: maxBytes)
        let hint = zip.deletingPathExtension().lastPathComponent.lowercased()
        return try NodeBundle(kind: kind, entries: entries, hint: hint)
    }
}
