import Foundation
import Testing
@testable import DuskShell

/// The exit line as the app writes it (`exit_output` in English).
private func exitLine(_ code: Int, _ text: String) -> String { "Exit code \(code)\n\(text)" }

private let fixed = UUID(uuidString: "0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9")!
private let id = "0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9"

@Suite struct WorkspaceCheckCommands {
    @Test func theBuiltInShellUsesEchoAndLs() {
        let check = WorkspaceCheck(id: fixed)
        #expect(check.id == id && check.directory == ".dusk-check-\(id)")
        #expect(check.steps.map(\.stage) == WorkspaceCheck.Stage.allCases)
        #expect(check.steps.map(\.command) == [
            "umask 077 && mkdir .dusk-check-\(id) && cd .dusk-check-\(id) && echo -n \(id) > first && cat first",
            "cd .dusk-check-\(id) && echo -n -ok >> first && mv first second && cat second",
            "cd .dusk-check-\(id) && test -f second && rm second && cd .. && rmdir .dusk-check-\(id) && test ! -e .dusk-check-\(id) && printf 'clean'",
            "echo stdout-test; ls stderr-test; exit 7",
        ])
    }

    @Test func eachCheckHasItsOwnFolder() {
        #expect(WorkspaceCheck().id != WorkspaceCheck().id)
    }
}

@Suite struct WorkspaceCheckResults {
    private let steps = WorkspaceCheck(id: fixed).steps

    @Test func fileStepsNeedExitZeroAndTheExactText() {
        #expect(steps[0].passes(exitLine(0, id) + "\n \t", format: exitLine))
        #expect(!steps[0].passes(exitLine(1, id), format: exitLine))
        #expect(!steps[0].passes(exitLine(0, id + "x"), format: exitLine))
        #expect(!steps[0].passes("Timed out", format: exitLine))
        #expect(steps[1].passes(exitLine(0, "\(id)-ok"), format: exitLine))
        #expect(steps[2].passes(exitLine(0, "clean\n"), format: exitLine))
        #expect(!steps[2].passes(exitLine(0, "clean up"), format: exitLine))
    }

    @Test func theStreamStepNeedsExitSevenAndBothLines() {
        #expect(steps[3].passes(exitLine(7, "stdout-test\nls: stderr-test: No such file or directory\n"), format: exitLine))
        #expect(steps[3].passes(exitLine(7, "stderr-test\nstdout-test"), format: exitLine))
        #expect(!steps[3].passes(exitLine(0, "stdout-test\nstderr-test"), format: exitLine))
        #expect(!steps[3].passes(exitLine(7, "stdout-test"), format: exitLine))
        #expect(!steps[3].passes(exitLine(7, "stderr-test"), format: exitLine))
    }
}
