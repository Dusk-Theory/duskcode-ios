// Where a command runs when its project asks for a-Shell. The terminal lives in the app,
// but commands run in a-Shell when it is set up. When it is not, a manual command may run
// in the built-in shell if it only needs the built-in commands (a chip the user taps), and
// the model's command waits for the user's choice (D20): set up a-Shell, run this one
// command in the built-in shell, or stop. The tool result names the shell that ran.
import DuskCore
import DuskShell
import UIKit

@MainActor enum ShellRouter {
    /// a-Shell and Shortcuts are installed, so the Shortcut round trip can start. Whether the
    /// Shortcut itself exists is only known once it runs.
    static func aShellReady() -> Bool {
        guard let shortcuts = URL(string: "shortcuts://"), let shell = URL(string: "ashell:") else { return false }
        return UIApplication.shared.canOpenURL(shortcuts) && UIApplication.shared.canOpenURL(shell)
    }

    /// The built-in shell's commands (`commandDictionary.plist`) and builtins.
    static let builtInCommands: Set<String> = {
        let url = Bundle.main.url(forResource: "commandDictionary", withExtension: "plist")
        let names = url.flatMap { NSDictionary(contentsOf: $0) as? [String: Any] }.map { Set($0.keys) } ?? []
        return names.union(Builtins.names)
    }()

    /// Every program of `line` exists in the built-in shell.
    static func builtInOnly(_ line: String) -> Bool {
        CommandRoute.builtInOnly(line, available: builtInCommands)
    }
}

extension Execution {
    /// What the model gets: the shell that actually ran the command, then the output.
    var toolOutput: String {
        uiString(termux ? "ran_ashell" : "ran_builtin", table: .terminal) + "\n" + output
    }
}
