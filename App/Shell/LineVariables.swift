// The variables the app adds to one line's environment, on top of the process environment that
// every line starts from: they go to the line's dash alone (`IOSSystemShell.runInDash`), so a
// line beside it never sees them and none outlives its line.
import Foundation

struct LineVariables {
    let all: [(String, String)]

    /// `size`: the terminal's, for a typed line; nil for any other line.
    init(_ request: ShellRequest, cwd: URL, size: (columns: Int, rows: Int)?) {
        let path = cwd.path(percentEncoded: false)
        // dash's `pwd` prints PWD as it is: no trailing slash, as a shell has it.
        var variables = [("PWD", path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path)]
        if request.colors {
            variables += [("CLICOLOR", "1"), ("CLICOLOR_FORCE", "1")]
        }
        if request.colors || request.input != nil {
            variables += [("TERM", "xterm-256color"), ("COLORTERM", "truecolor")]
        }
        if let size {
            variables += [("COLUMNS", String(size.columns)), ("LINES", String(size.rows))]
        }
        all = variables
    }
}
