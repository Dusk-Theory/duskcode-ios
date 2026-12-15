// Which mode decides a command (the chat's choice over the global default), and the
// workspace guard: commands that name the app's own data or an `.ssh` folder are refused in
// every mode.
import Foundation

/// The access mode in force for a command and the path guard in front of every mode.
///
/// There is no OS sandbox between the built-in shell and the app: a command runs inside
/// the app process. The guard refuses what plainly reaches the app's data (`Library/`,
/// where Application Support, the database, saved prompts and caches live, and `dusk.db`
/// anywhere) and what decides which SSH hosts are trusted (`.ssh`); it reads the words the
/// shell would see and the raw text, and treats a glob that could match those names the
/// same. It is a guard against mistakes and plain prompt injection, not a sandbox.
public enum AccessPolicy {
    /// The chat's mode (a `CommandMode` raw value) when it chose one, else `global`.
    public static func mode(global: CommandMode, chat: String?) -> CommandMode {
        chat.flatMap(CommandMode.init(rawValue:)) ?? global
    }

    /// The command names the app's data and must not run, whatever the mode.
    public static func touchesAppData(_ command: String) -> Bool {
        parts(of: command).contains { part in part.hasPrefix("dusk.db") || matches(part, appData) }
    }

    /// The command names an `.ssh` folder: its `config` and `known_hosts` decide which hosts
    /// ssh, scp and sftp trust and which keys they use, so the model must not change them
    /// (nor read the keys). The user changes them at the terminal.
    public static func touchesSSH(_ command: String) -> Bool {
        parts(of: command).contains { matches($0, [".ssh"]) }
    }

    private static let appData = ["library", "dusk.db", "dusk.db-wal", "dusk.db-shm", "dusk.db-journal"]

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
