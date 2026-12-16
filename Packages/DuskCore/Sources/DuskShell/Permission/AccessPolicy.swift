// Which mode decides a command (the chat's choice over the global default), and the
// workspace guard: commands that name the app's own data are refused in every mode, and
// commands that name an `.ssh` folder outside Full access.
import Foundation

/// The access mode in force for a command and the path guard in front of every mode.
///
/// There is no OS sandbox between the built-in shell and the app: a command runs inside
/// the app process. The guard refuses what plainly reaches the app's data (the container's
/// `Library` folder, where Application Support, the database, saved prompts and caches
/// live, named by its absolute path, and `dusk.db` anywhere) and, outside Full access, what
/// decides which SSH hosts are trusted (`.ssh`); it reads the words the shell would see and
/// the raw text, and treats a glob that could match those names the same. It is a guard
/// against mistakes and plain prompt injection, not a sandbox.
public enum AccessPolicy {
    /// The chat's mode (a `CommandMode` raw value) when it chose one, else `global`.
    public static func mode(global: CommandMode, chat: String?) -> CommandMode {
        chat.flatMap(CommandMode.init(rawValue:)) ?? global
    }

    /// The command names the app's data and must not run, whatever the mode: `dusk.db*`
    /// anywhere, or a path inside `library` (absolute paths of the container's Library
    /// folder). A folder that is merely called library (`src/library`) is not the app's.
    /// With the shell's `home` and the command's working folder `pwd` (absolute paths),
    /// `~/../../Library` and `../../../Library` are seen for what they are too.
    public static func touchesAppData(_ command: String, library: [String] = containerLibrary,
                                      home: String = "~", pwd: String = ".") -> Bool {
        if parts(of: command).contains(where: { matches($0, appData) || $0.hasPrefix("dusk.db") }) { return true }
        let roots = library.map(components(ofPath:)).filter { !$0.isEmpty }
        return paths(of: command, home: home, pwd: pwd).contains { path in roots.contains { within(path, $0) } }
    }

    /// The command names an `.ssh` folder: its `config` and `known_hosts` decide which hosts
    /// ssh, scp and sftp trust and which keys they use. Refused outside Full access.
    public static func touchesSSH(_ command: String) -> Bool {
        parts(of: command).contains { matches($0, [".ssh"]) }
    }

    /// The app container's Library folder as a command may name it: its path, and the same
    /// through /private (on iOS /var is a link to /private/var).
    public static let containerLibrary: [String] = {
        let home = NSHomeDirectory()
        var paths = [home + "/Library"]
        if home.hasPrefix("/private/") {
            paths.append(String(home.dropFirst("/private".count)) + "/Library")
        } else {
            paths.append("/private" + home + "/Library")
        }
        return paths
    }()

    private static let appData = ["dusk.db", "dusk.db-wal", "dusk.db-shm", "dusk.db-journal"]

    /// Words of the raw text and of what the shell would see that may be absolute paths.
    /// Relative words are taken from `pwd` when it is absolute.
    private static func paths(of command: String, home: String, pwd: String) -> [[String]] {
        let separators = CharacterSet(charactersIn: " \t\n'\"`;|&()<>=$,:{}").union(.whitespacesAndNewlines)
        var words = command.components(separatedBy: separators)
        for step in ShellScript.steps(command) {
            words += ShellScript.words(step.text, home: home, pwd: pwd, status: 0).map(\.text)
        }
        let relative = pwd.hasPrefix("/") ? pwd + "/" : nil
        return words.compactMap { word in
            if word.hasPrefix("/") { return word }
            return word.isEmpty ? nil : relative.map { $0 + word }
        }.map(components(ofPath:))
    }

    /// The lowercased components of an absolute path, `.` dropped and `..` applied.
    private static func components(ofPath path: String) -> [String] {
        var result: [String] = []
        for part in path.lowercased().split(separator: "/").map(String.init) where part != "." {
            if part == ".." { _ = result.popLast() } else { result.append(part) }
        }
        return result
    }

    /// `path` is `root` or inside it; a component of `path` may be a glob that matches.
    private static func within(_ path: [String], _ root: [String]) -> Bool {
        guard path.count >= root.count else { return false }
        return zip(path, root).allSatisfy { part, name in
            part == name || part.contains(where: { "*?[".contains($0) }) && fnmatch(part, name, FNM_CASEFOLD) == 0
        }
    }

    /// The parts of the raw text and of the words the shell would see.
    private static func parts(of command: String) -> [String] {
        var parts = components(of: command)
        for step in ShellScript.steps(command) {
            for word in ShellScript.words(step.text, home: "~", pwd: ".", status: 0) {
                parts += components(of: word.text)
            }
        }
        return parts
    }

    /// Path components and words of `text`, lowercased, split at `/` and at characters
    /// that end a shell word.
    private static func components(of text: String) -> [String] {
        let separators = CharacterSet(charactersIn: "/\\ \t\n'\"`;|&()<>=$,:{}").union(.whitespacesAndNewlines)
        return text.lowercased().components(separatedBy: separators).filter { !$0.isEmpty }
    }

    private static func matches(_ part: String, _ names: [String]) -> Bool {
        if names.contains(part) { return true }
        // A glob such as `Lib*` or `dusk.?b` could expand to a protected name; one with
        // fewer than two literal characters (`*`, `d*`) is too common to refuse.
        guard part.contains(where: { "*?[".contains($0) }), part.filter({ !"*?[]".contains($0) }).count >= 2 else {
            return false
        }
        return names.contains { fnmatch(part, $0, FNM_CASEFOLD) == 0 }
    }
}
