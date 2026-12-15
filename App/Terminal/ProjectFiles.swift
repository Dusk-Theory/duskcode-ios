// Safe entry into a project folder and the before/after inventory behind the Changes
// report.
import DuskCore
import Foundation

func quotePath(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// A relative path of plain components: no empty, "." or ".." parts, no control characters.
func validPath(_ path: String) -> Bool {
    !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && path.count <= 300
        && !path.unicodeScalars.contains { $0.properties.generalCategory == .control }
        && !path.split(separator: "/", omittingEmptySubsequences: false).contains { $0.isEmpty || $0 == "." || $0 == ".." }
}

/// Shell lines that walk into `path` one component at a time, refusing symlinks, so a
/// missing folder never falls back to HOME. Empty for no project. Used for a-Shell; the
/// built-in shell enters the folder through `Terminal.enter`.
func enterProject(_ path: String, create: Bool = false) -> String {
    guard !path.isEmpty else { return "" }
    precondition(validPath(path))
    return path.split(separator: "/").map { component -> String in
        let part = quotePath("./\(component)")
        let make = create ? "([ -d \(part) ] || mkdir \(part)) && " : ""
        return "[ ! -L \(part) ] && \(make)cd \(part) || exit 125"
    }.joined(separator: "\n") + "\n"
}

/// Text files of a project, the names left out, and whether the walk stopped early.
struct ProjectInventory: Sendable, Equatable {
    var text: [String: String] = [:]
    var skipped: Set<String> = []
    var partial = false

    static let fileLimit = 128
    static let sizeLimit = 32768
    static let totalLimit = 98304

    /// Folders and files never looked at (`find -prune` on Android).
    private static let pruned: Set<String> = ["node_modules", "target", "build", "dist", "__pycache__", "vendor"]
    /// Names never read: keys, databases, binaries, secrets.
    private static let suffixes = [".key", ".pem", ".p12", ".jks", ".keystore", ".db", ".lock", ".jar", ".apk",
                                   ".so", ".class", ".png", ".jpg", ".zip", ".env", "/local.properties"]
    private static let fragments = ["/credentials", "/secrets"]

    private static func excluded(_ path: String) -> Bool {
        suffixes.contains { path.hasSuffix($0) } || fragments.contains { path.contains($0) }
            || path.contains(".sqlite")
    }

    /// Inventory of `folder`, read directly: both environments work on the same files
    /// in Documents/workspace. The same limits as Android: 128 files, 32 KiB each,
    /// 96 KiB in total; hidden names and build folders are not entered.
    static func capture(_ folder: URL) -> ProjectInventory? {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue,
              let walk = manager.enumerator(at: folder, includingPropertiesForKeys: keys, options: [],
                                            errorHandler: { _, _ in true }) else { return nil }
        let base = folder.resolvingSymlinksInPath().path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        var inventory = ProjectInventory()
        var count = 0
        var total = 0
        for case let url as URL in walk {
            let name = url.lastPathComponent
            if name.hasPrefix(".") || pruned.contains(name) {
                walk.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            // Regular files only, as `find -type f`: no symlinks, no folders.
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
            let full = url.resolvingSymlinksInPath().path(percentEncoded: false)
            let relative = full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count))
                : url.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
            if excluded("./" + relative) { continue }
            count += 1
            if count > fileLimit {
                inventory.partial = true
                break
            }
            guard let size = values?.fileSize else {
                inventory.partial = true
                continue
            }
            if size > sizeLimit || total + size > totalLimit {
                inventory.skipped.insert(relative)
                continue
            }
            total += size
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                inventory.skipped.insert(relative)
                continue
            }
            let bytes = (try? handle.read(upToCount: sizeLimit + 1)) ?? Data()
            try? handle.close()
            if bytes.count > sizeLimit || bytes.contains(0) {
                inventory.skipped.insert(relative)
            } else if let decoded = String(data: bytes, encoding: .utf8) {
                inventory.text[relative] = decoded
            } else {
                inventory.skipped.insert(relative)
            }
        }
        return inventory
    }
}

extension Terminal {
    /// Run `action` between two inventories of the project and attach their difference to
    /// the report. Without a project the action runs alone.
    func tracked(root: String, termux: Bool, action: @Sendable () async throws -> Execution) async throws -> Execution {
        guard !root.isEmpty else { return try await action() }
        let folder = Terminal.enter(root)
        let before = folder.flatMap(ProjectInventory.capture)
        let result = try await action()
        let after = folder.flatMap(ProjectInventory.capture)
        var report = result.report
        if let before, let after {
            let ignore = before.skipped.union(after.skipped)
            // Never invent creations or deletions when one inventory is incomplete.
            let left = before.text.filter { !ignore.contains($0.key) && (!after.partial || after.text[$0.key] != nil) }
            let right = after.text.filter { !ignore.contains($0.key) && (!before.partial || before.text[$0.key] != nil) }
            report.changes = diff(left, right, before.partial || after.partial || !ignore.isEmpty)
        } else {
            report.changes = Changes(files: [], partial: true)
        }
        var tracked = result
        tracked.report = report
        return tracked
    }
}
