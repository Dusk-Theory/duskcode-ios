import Foundation

extension Terminal {
    /// "Check files and output": four commands through the same adapter as an interactive
    /// or approved model command. They create, edit, rename and delete a file in a random
    /// folder and check stdout, stderr and exit code 7. a-Shell runs the Android commands
    /// as they are (dash); the built-in shell has no `printf` redirection to stderr, so it
    /// writes with `echo` and gets its stderr line from `ls` of a missing name.
    func checkWorkspace(termux: Bool, timeout: Int, root: String = "") async throws -> Execution {
        let id = UUID().uuidString.lowercased()
        let dir = ".dusk-check-\(id)"
        let label = uiString("test_files", table: .terminal, dir)
        func failure(_ step: String, _ result: Execution) -> Execution {
            Execution(command: label, output: uiString("check_failed", table: .terminal, step, result.output), termux: termux)
        }
        func ok(_ result: Execution, _ text: String) -> Bool {
            result.output.trimmingTrailingWhitespace() == uiString("exit_output", table: .terminal, 0, text)
        }

        let commands: (create: String, edit: String, clean: String, streams: String)
        if termux {
            commands = ("umask 077 && mkdir \(dir) && cd \(dir) && printf '%s' \(id) > first && cat first",
                        "cd \(dir) && printf '%s' '-ok' >> first && mv first second && cat second",
                        "cd \(dir) && test -f second && rm second && cd .. && rmdir \(dir) && test ! -e \(dir) && printf 'clean'",
                        "printf 'stdout-test\\n'; printf 'stderr-test\\n' >&2; exit 7")
        } else {
            commands = ("umask 077 && mkdir \(dir) && cd \(dir) && echo -n \(id) > first && cat first",
                        "cd \(dir) && echo -n -ok >> first && mv first second && cat second",
                        "cd \(dir) && test -f second && rm second && cd .. && rmdir \(dir) && test ! -e \(dir) && printf 'clean'",
                        "echo stdout-test; ls stderr-test; exit 7")
        }

        let created = try await execute(commands.create, termux: termux, timeout: timeout, root: root)
        if !ok(created, id) { return failure(uiString("create_step", table: .terminal), created) }
        let changed = try await execute(commands.edit, termux: termux, timeout: timeout, root: root)
        if !ok(changed, "\(id)-ok") { return failure(uiString("edit_step", table: .terminal), changed) }
        let removed = try await execute(commands.clean, termux: termux, timeout: timeout, root: root)
        if !ok(removed, "clean") { return failure(uiString("clean_step", table: .terminal), removed) }
        let code = try await execute(commands.streams, termux: termux, timeout: timeout, root: root)
        if !code.output.hasPrefix(uiString("exit_output", table: .terminal, 7, "")) || !code.output.contains("stdout-test")
            || !code.output.contains("stderr-test") {
            return failure(uiString("streams_step", table: .terminal), code)
        }
        return Execution(command: label, output: uiString("check_success", table: .terminal) + uiString("check_report", table: .terminal, id), termux: termux)
    }
}

private extension String {
    /// The text without trailing whitespace and newlines.
    func trimmingTrailingWhitespace() -> String {
        var text = self
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return text
    }
}
