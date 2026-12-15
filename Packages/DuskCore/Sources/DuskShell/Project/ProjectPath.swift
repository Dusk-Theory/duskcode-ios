// The folder of a project: which relative paths may name one, and how both environments
// walk into it without following symlinks, so a missing folder never falls back to HOME.
import Foundation

/// `path` in single quotes for sh: every character literal, `'` written as `'\''`.
///
/// Works on Unicode scalars, as sh reads bytes: a quote followed by a combining mark is one
/// Character to Swift, and a Character-level replace would leave it unescaped.
public func quotePath(_ path: String) -> String {
    var quoted = String.UnicodeScalarView()
    quoted.append("'")
    for scalar in path.unicodeScalars {
        if scalar == "'" { quoted.append(contentsOf: "'\\''".unicodeScalars) } else { quoted.append(scalar) }
    }
    quoted.append("'")
    return String(quoted)
}

/// A relative path of plain components: no empty, "." or ".." parts, no control characters.
public func validPath(_ path: String) -> Bool {
    !path.isBlank && path.count <= 300
        && !path.unicodeScalars.contains { $0.properties.generalCategory == .control }
        && !pathComponents(path).contains { $0.isEmpty || $0 == "." || $0 == ".." }
}

/// `path` split at every "/" scalar, empty parts kept. Splitting Characters would miss a
/// slash joined to a following combining mark: "../\u{301}" would be one part, while the
/// file system and sh see ".." and "\u{301}".
func pathComponents(_ path: String) -> [String] {
    path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
}

/// Shell lines that walk into `path` one component at a time, refusing symlinks, so a
/// missing folder never falls back to HOME. Empty for no project. Used for a-Shell; the
/// built-in shell enters the folder through `projectFolder(_:in:create:)`.
/// A `path` that is not `validPath` gives a line that only fails (exit 125), instead of
/// trapping on a path that came from stored data.
public func enterProject(_ path: String, create: Bool = false) -> String {
    guard !path.isEmpty else { return "" }
    guard validPath(path) else { return "exit 125\n" }
    return pathComponents(path).map { component -> String in
        let part = quotePath("./\(component)")
        let make = create ? "([ -d \(part) ] || mkdir \(part)) && " : ""
        return "[ ! -L \(part) ] && \(make)cd \(part) || exit 125"
    }.joined(separator: "\n") + "\n"
}

/// Walk into `root` under `workspace` one component at a time like `enterProject`: refuse
/// symlinks, optionally create missing folders, never fall back to the workspace. Creates
/// `workspace` itself when it is missing; an empty `root` is the workspace. nil when the
/// project cannot be entered (the shell's exit code 125).
public func projectFolder(_ root: String, in workspace: URL, create: Bool = false) -> URL? {
    let manager = FileManager.default
    var folder = workspace
    if !manager.fileExists(atPath: folder.path(percentEncoded: false)) {
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    guard !root.isEmpty else { return folder }
    guard validPath(root) else { return nil }
    for component in pathComponents(root) {
        // Without a trailing slash: lstat("link/") follows the link.
        let entry = folder.appending(path: component, directoryHint: .notDirectory)
        folder = folder.appending(path: component, directoryHint: .isDirectory)
        var info = stat()
        if lstat(entry.path(percentEncoded: false), &info) != 0 {
            guard create, (try? manager.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else {
                return nil
            }
            continue
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
    }
    return folder
}

extension String {
    /// Empty or only whitespace and newlines (DuskCore's `isBlank`, kept here so DuskShell
    /// does not depend on DuskCore).
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
