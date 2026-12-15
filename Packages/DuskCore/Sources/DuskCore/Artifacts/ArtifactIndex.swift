// The walk over a chat's folders and the deletion of one file. The shell, a-Shell and the
// Files app write these folders, so links are never followed: the walk skips them, and a
// deletion opens each folder on the way with O_NOFOLLOW and removes the file relative to its
// folder, so a link swapped in meanwhile cannot redirect it (CWE-22, CWE-59, CWE-367).
import Foundation

/// Lists and deletes artifacts under root folders.
public enum ArtifactIndex {
    /// Most files listed.
    public static let maxFiles = 2_000
    /// Deepest folder entered below a root (the root's own files are at depth 1).
    public static let maxDepth = 6
    /// Folders that hold tools' state rather than the chat's work.
    static let skipped: Set<String> = ["node_modules", ".git", ".build", "__pycache__"]

    /// The files under each root, newest first. Hidden files, links and anything that is
    /// not a regular file are left out.
    public static func scan(_ roots: [(root: Artifact.Root, url: URL)]) -> ArtifactList {
        var list = ArtifactList()
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey,
                                      .contentModificationDateKey]
        for (root, url) in roots {
            var queue: [(folder: URL, path: String, depth: Int)] = [(url, "", 1)]
            while let (folder, prefix, depth) = queue.popLast() {
                let entries = (try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
                for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let name = entry.lastPathComponent
                    guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true,
                          !skipped.contains(name) else { continue }
                    let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
                    if values.isDirectory == true {
                        if depth < maxDepth { queue.append((entry, path, depth + 1)) } else { list.truncated = true }
                    } else if values.isRegularFile == true {
                        guard list.items.count < maxFiles else {
                            list.truncated = true
                            break
                        }
                        list.items.append(Artifact(root: root, path: path, url: entry, kind: Artifact.kind(of: name),
                                                   bytes: Int64(values.fileSize ?? 0), modified: values.contentModificationDate))
                    }
                }
            }
        }
        list.items.sort { ($0.modified ?? .distantPast, $1.id) > ($1.modified ?? .distantPast, $0.id) }
        return list
    }

    /// Delete the regular file at `path` under `root`. `dusk.missing_artifact` when a
    /// component is empty, "." or "..", a folder on the way is a link or not a folder, or the
    /// file is not a regular file.
    public static func delete(_ path: String, under root: URL) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.count <= maxDepth,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 && !$0.contains("\0") })
        else { throw DuskError.missingArtifact }
        var folder = open(root.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw DuskError.missingArtifact }
        defer { close(folder) }
        for part in parts.dropLast() {
            let next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw DuskError.missingArtifact }
            close(folder)
            folder = next
        }
        let name = parts[parts.count - 1]
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              unlinkat(folder, name, 0) == 0 else { throw DuskError.missingArtifact }
    }
}
