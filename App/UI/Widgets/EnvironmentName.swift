/// Short name of a shell environment as the user sees it.
func environmentName(_ termux: Bool) -> String { termux ? "a-Shell" : "iOS" }

/// The folder both environments start in: the built-in shell directly, a-Shell through
/// its `duskcode` bookmark of the same folder (`AShellShortcut.bookmark`).
let workspaceFolder = "Documents/workspace"
