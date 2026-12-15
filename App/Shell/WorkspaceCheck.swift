// Runs DuskShell's WorkspaceCheck through the terminal and reports it in the user's language.
import DuskShell
import Foundation

extension Terminal {
    /// "Check files and output": the steps of `WorkspaceCheck` through the same adapter as an
    /// interactive or approved model command, stopping at the first that fails.
    func checkWorkspace(termux: Bool, timeout: Int, root: String = "") async throws -> Execution {
        let check = WorkspaceCheck(termux: termux)
        let label = uiString("test_files", table: .terminal, check.directory)
        for step in check.steps {
            let result = try await execute(step.command, termux: termux, timeout: timeout, root: root)
            if !step.passes(result.output, format: { uiString("exit_output", table: .terminal, $0, $1) }) {
                return Execution(command: label, output: uiString("check_failed", table: .terminal, Self.name(step.stage), result.output),
                                 termux: termux)
            }
        }
        return Execution(command: label, output: uiString("check_success", table: .terminal) + uiString("check_report", table: .terminal, check.id),
                         termux: termux)
    }

    /// The name of a step in a failure report.
    private static func name(_ stage: WorkspaceCheck.Stage) -> String {
        switch stage {
        case .create: uiString("create_step", table: .terminal)
        case .edit: uiString("edit_step", table: .terminal)
        case .clean: uiString("clean_step", table: .terminal)
        case .streams: uiString("streams_step", table: .terminal)
        }
    }
}
