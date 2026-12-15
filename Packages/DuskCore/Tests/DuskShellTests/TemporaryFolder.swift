import Foundation

/// A fresh folder under the temporary directory, removed when the value goes away.
final class TemporaryFolder {
    /// The folder by its real path (on macOS /var is a link to /private/var, and
    /// `resolvingSymlinksInPath` keeps /var).
    let url: URL

    init() throws {
        let made = FileManager.default.temporaryDirectory.appending(path: "dusk-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)
        guard let real = realPath(made) else { throw CocoaError(.fileNoSuchFile) }
        url = URL(filePath: real, directoryHint: .isDirectory)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// Create folder `path` (relative) and its parents.
    func make(_ path: String) throws {
        try FileManager.default.createDirectory(at: url.appending(path: path), withIntermediateDirectories: true)
    }

    /// Write `text` to file `path` (relative), creating its folder.
    func write(_ path: String, _ text: String) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// Make `path` (relative) a symlink to `destination`, written as given.
    func link(_ path: String, to destination: String) throws {
        try FileManager.default.createSymbolicLink(atPath: url.appending(path: path).path, withDestinationPath: destination)
    }
}

/// The path of `url` with every symlink resolved, as realpath(3) gives it; nil when it does
/// not exist.
func realPath(_ url: URL) -> String? {
    guard let real = realpath(url.path(percentEncoded: false), nil) else { return nil }
    defer { free(real) }
    return String(cString: real)
}
