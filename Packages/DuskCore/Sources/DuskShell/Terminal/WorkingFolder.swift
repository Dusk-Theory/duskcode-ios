// The terminal's working folder between commands. Each command runs in a fresh shell, so a
// `cd` lasts only for its own line; the terminal remembers where the line ended and starts
// the next one there. The folder is kept as a path relative to the workspace and accepted
// only when it can be entered from the workspace without following a symlink
// (`projectFolder`), so a `cd` through a link can never move the terminal outside.
import Foundation

public enum WorkingFolder {
    /// `url` as a path relative to `workspace` ("" for the workspace itself), or nil when it
    /// lies outside it or cannot be entered without a symlink.
    public static func relative(_ url: URL, in workspace: URL) -> String? {
        let target = components(url)
        // On a device the workspace may be reached as /var or /private/var.
        for base in [workspace, workspace.resolvingSymlinksInPath()].map(components) {
            guard target.count >= base.count, Array(target.prefix(base.count)) == base else { continue }
            let path = target.dropFirst(base.count).joined(separator: "/")
            return accepts(path, in: workspace) ? path : nil
        }
        return nil
    }

    /// A saved relative path, if it is still a folder inside `workspace` reached without
    /// symlinks.
    public static func accepts(_ path: String, in workspace: URL) -> Bool {
        guard path.isEmpty || validPath(path) else { return false }
        return projectFolder(path, in: workspace) != nil
    }

    /// The path as the prompt shows it: `~` is the workspace (the shell's HOME).
    public static func display(_ path: String) -> String {
        path.isEmpty ? "~" : "~/" + path
    }

    private static func components(_ url: URL) -> [String] {
        url.standardizedFileURL.path(percentEncoded: false).split(separator: "/").map(String.init)
    }
}
