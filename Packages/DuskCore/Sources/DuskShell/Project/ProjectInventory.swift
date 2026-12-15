// The text files of a project folder, read before and after a command for the Changes
// report: which files are read, which are never looked at, and the size limits.
import Foundation

/// Text files of a project, the names left out, and whether the walk stopped early.
public struct ProjectInventory: Sendable, Equatable {
    /// Text of each file read, by path relative to the folder.
    public internal(set) var text: [String: String] = [:]
    /// Files seen but not read: too large, past the total, binary, not UTF-8 or unreadable.
    public internal(set) var skipped: Set<String> = []
    /// The walk stopped early or a size was unknown: absent files may still exist.
    public internal(set) var partial = false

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
    public static func capture(_ folder: URL) -> ProjectInventory? {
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
