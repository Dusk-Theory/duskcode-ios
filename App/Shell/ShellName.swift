/// The shell as the user sees it: one built-in terminal, whatever runs underneath.
var shellName: String { uiString("shell_name", table: .terminal) }

/// The folder the shell starts in and every project lives under (`IOSSystemShell.workspace`).
let workspaceFolder = "Documents/workspace"
