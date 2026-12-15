// Node folders on disk: read a node file, list and read the other files of its folder,
// install a checked bundle, replace the node file, remove the folder. Links are never
// followed: every part of a path is looked at with lstat and files are opened with
// O_NOFOLLOW, because the built-in shell can write anywhere in the sandbox.
import Foundation

enum NodeFolder {
    /// The most bytes of one extra file `load_skill` reads.
    static let maxReadBytes = 64 * 1024

    /// The node file of folder `name` under `root` (`<root>/<kind folder>/<name>/<file>`).
    static func nodeFile(_ root: URL, _ kind: CatalogNode.Kind, _ name: String) throws -> URL {
        guard CatalogNode.validName(name) else { throw DuskError.nodeName }
        return root.appending(path: kind.folder).appending(path: name).appending(path: kind.file)
    }

    /// The names of the real folders under `<root>/<kind folder>` that could be nodes.
    static func names(_ root: URL, _ kind: CatalogNode.Kind, limit: Int) -> [String] {
        let folder = root.appending(path: kind.folder, directoryHint: .isDirectory)
        guard isFolder(folder) else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.filter { CatalogNode.validName($0) && isFolder(folder.appending(path: $0)) }.sorted().prefix(limit).map { $0 }
    }

    /// The bytes of a regular file of at most `limit` bytes, opened without following a link.
    static func readRegular(_ url: URL, limit: Int) throws -> Data {
        let descriptor = open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw errno == ELOOP ? DuskError.nodeLink : DuskError.nodeMissing }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw DuskError.nodeLink }
        guard info.st_size <= limit else { throw DuskError.nodeTooLarge }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw DuskError.nodeTooLarge }
        return data
    }

    /// The node file of `name`, through real folders only.
    static func readNode(_ root: URL, _ kind: CatalogNode.Kind, _ name: String) throws -> Data {
        let file = try nodeFile(root, kind, name)
        guard isFolder(file.deletingLastPathComponent()) else { throw DuskError.nodeMissing }
        return try readRegular(file, limit: CatalogNode.maxFileBytes)
    }

    /// The other files of a node's folder, relative and sorted: no hidden ones, none through
    /// a link, at most `NodeBundle.maxFiles`.
    static func files(_ root: URL, _ kind: CatalogNode.Kind, _ name: String) -> [String] {
        guard let folder = try? nodeFile(root, kind, name).deletingLastPathComponent(), isFolder(folder) else { return [] }
        var found: [String] = []
        var pending: [(URL, String, Int)] = [(folder, "", 0)]
        while let (url, prefix, depth) = pending.popLast(), found.count < NodeBundle.maxFiles {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? []
            for child in names.sorted() where !child.hasPrefix(".") {
                let path = url.appending(path: child)
                let relative = prefix + child
                if isFolder(path), depth < NodeBundle.maxDepth {
                    pending.append((path, relative + "/", depth + 1))
                } else if isRegular(path), relative != kind.file {
                    found.append(relative)
                }
            }
        }
        return found.sorted().prefix(NodeBundle.maxFiles).map { $0 }
    }

    /// The UTF-8 text of `path` in a node's folder, at most `maxReadBytes`.
    static func readText(_ root: URL, _ kind: CatalogNode.Kind, _ name: String, path: String) throws -> String {
        var url = try nodeFile(root, kind, name).deletingLastPathComponent()
        guard isFolder(url) else { throw DuskError.nodeMissing }
        let parts = try NodeBundle.parts(path)
        guard !parts.contains(where: { $0.hasPrefix(".") }) else { throw DuskError.nodePath }
        for part in parts.dropLast() {
            url.append(path: part)
            guard isFolder(url) else { throw DuskError.nodeMissing }
        }
        let data = try readRegular(url.appending(path: parts[parts.count - 1]), limit: maxReadBytes)
        guard let text = String(data: data, encoding: .utf8) else { throw DuskError.nodeNotText }
        return text
    }

    /// Write `bundle` as a new folder under `root`. It is written beside the others under a
    /// hidden name and moved into place, so a failure leaves nothing half written.
    /// `dusk.node_taken` when the folder exists.
    static func install(_ bundle: NodeBundle, under root: URL) throws {
        let kind = bundle.node.kind
        let parent = root.appending(path: kind.folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        guard isFolder(parent) else { throw DuskError.nodeLink }
        let target = parent.appending(path: bundle.node.name)
        guard !exists(target) else { throw DuskError.nodeTaken }
        let staging = parent.appending(path: ".import-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        for (path, data) in bundle.files {
            let parts = try NodeBundle.parts(path)
            let file = parts.reduce(staging) { $0.appending(path: $1) }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: [.withoutOverwriting])
        }
        do {
            try FileManager.default.moveItem(at: staging, to: target)
        } catch {
            throw exists(target) ? DuskError.nodeTaken : error
        }
    }

    /// Replace the node file of an existing folder with `text`, atomically.
    static func save(_ text: String, _ root: URL, _ kind: CatalogNode.Kind, _ name: String) throws {
        let file = try nodeFile(root, kind, name)
        guard isFolder(file.deletingLastPathComponent()), isRegular(file) || !exists(file) else { throw DuskError.nodeMissing }
        try Data(text.utf8).write(to: file, options: [.atomic])
    }

    /// Remove the folder of `name`; a link in its place is removed, never followed.
    static func remove(_ root: URL, _ kind: CatalogNode.Kind, _ name: String) throws {
        let folder = try nodeFile(root, kind, name).deletingLastPathComponent()
        guard isFolder(folder.deletingLastPathComponent()) else { return }
        if exists(folder) { try FileManager.default.removeItem(at: folder) }
    }

    // MARK: lstat

    static func isFolder(_ url: URL) -> Bool { kind(url) == S_IFDIR }
    static func isRegular(_ url: URL) -> Bool { kind(url) == S_IFREG }
    static func exists(_ url: URL) -> Bool { kind(url) != nil }

    private static func kind(_ url: URL) -> mode_t? {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else { return nil }
        return info.st_mode & S_IFMT
    }
}
