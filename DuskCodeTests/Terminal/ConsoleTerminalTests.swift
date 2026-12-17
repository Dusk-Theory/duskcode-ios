// The terminal end to end: a line typed at the prompt runs through the real IOSSystemShell
// and ios_system, and its output lands in SwiftTerm's buffer with its colours; it reads the
// keyboard; the model's commands still cannot wait for input. Each test works in its own
// folder under the workspace and removes it.
import DuskCore
import DuskShell
import Foundation
import SwiftTerm
import Testing
@testable import DuskCode

@MainActor @Suite(.serialized, .oneShellTestAtATime)
struct ConsoleTerminalTests {
    @Test func typedCommandColoursReachTheScreen() async throws {
        try await withConsole { console, folder in
            let colored = "\u{1B}[31mred\u{1B}[0m plain\n"
            try colored.write(to: folder.appending(path: "colors.txt"), atomically: true, encoding: .utf8)
            type("cat colors.txt\r", into: console)
            try await waitIdle(console)

            let line = try #require(row(containing: "red plain", in: console.screen))
            let text = line.translateToString(trimRight: true)
            let start = try #require(text.range(of: "red plain")).lowerBound.utf16Offset(in: text)
            #expect(line[start].attribute.fg == .ansi256(code: 1), "red keeps its colour")
            #expect(line[start + 4].attribute.fg == .defaultColor, "the reset ends it")
            #expect(console.history.entries.last == "cat colors.txt")
        }
    }

    @Test func typedCommandReadsTheKeyboard() async throws {
        try await withConsole { console, _ in
            type("cat\r", into: console)
            #expect(console.busy)
            type("typed line\r", into: console)
            // Ctrl-D on an empty line ends the input, and cat with it.
            console.input([0x04])
            try await waitIdle(console)

            let rows = screenText(console.screen)
            #expect(rows.filter { $0 == "typed line" }.count == 2, "echoed once by the editor, once by cat: \(rows)")
            #expect(rows.last?.hasSuffix("$") == true, "the prompt is back: \(rows)")
        }
    }

    @Test func ctrlCStopsATypedCommand() async throws {
        try await withConsole { console, _ in
            let start = Date()
            type("sleep 20\r", into: console)
            try await Task.sleep(for: .milliseconds(300))
            console.input([0x03])
            try await waitIdle(console)
            #expect(Date().timeIntervalSince(start) < 10, "Ctrl-C ends sleep long before its 20 s")
        }
    }

    @Test func modelCommandThatWaitsForInputIsRefused() async throws {
        try await withConsole { console, _ in
            var result: Execution?
            console.run("vim notes.txt", seconds: 5) { result = $0 }
            try await waitIdle(console)
            let execution = try #require(result)
            #expect(execution.output.contains("vim"))
            #expect(execution.report.code == nil, "it never ran")
        }
    }

    @Test func modelCommandGetsNoKeyboard() async throws {
        try await withConsole { console, _ in
            var result: Execution?
            // cat with no file reads stdin: /dev/null ends it at once.
            console.run("cat", seconds: 5) { result = $0 }
            try await waitIdle(console)
            #expect(result?.report.code == 0)
        }
    }

    /// After a command could not be stopped, a typed line and the model's command are both
    /// refused: red on the screen, plain text for the model.
    @Test func taintedShellRefusesInRed() async throws {
        let taint = ShellTaint()
        taint.taint(.pythonAbandoned)
        try await withConsole(shell: IOSSystemShell(taint: taint)) { console, _ in
            type("echo typed\r", into: console)
            try await waitIdle(console)
            let refusal = uiString("shell_tainted", table: .terminal)
            let line = try #require(row(containing: String(refusal.prefix(20)), in: console.screen))
            let text = line.translateToString(trimRight: true)
            #expect(line[text.utf16.count - 1].attribute.fg == .ansi256(code: 1), "the refusal is red")
            #expect(!screenText(console.screen).contains("typed"), "echo ran")

            var result: Execution?
            console.run("echo model", seconds: 5) { result = $0 }
            try await waitIdle(console)
            let execution = try #require(result)
            #expect(execution.output == refusal + "\n", "the model gets the plain refusal")
            #expect(execution.report.code == nil, "it never ran")
        }
    }

    // MARK: Helpers

    private func type(_ text: String, into console: Console) {
        console.input(Array(text.utf8))
    }

    private func waitIdle(_ console: Console) async throws {
        for _ in 0..<300 where console.busy {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(!console.busy, "the command did not end")
    }

    /// The screen's rows as text, trailing blanks and empty rows dropped.
    private func screenText(_ screen: TerminalScreen) -> [String] {
        let terminal = screen.view.getTerminal()
        return (0..<terminal.rows).compactMap { terminal.getLine(row: $0)?.translateToString(trimRight: true) }
            .map { String($0.reversed().drop { $0 == " " }.reversed()) }
            .filter { !$0.isEmpty }
    }

    private func row(containing text: String, in screen: TerminalScreen) -> BufferLine? {
        let terminal = screen.view.getTerminal()
        return (0..<terminal.rows).lazy.compactMap { terminal.getLine(row: $0) }
            .first { $0.translateToString(trimRight: true).contains(text) }
    }

    /// A console whose prompt starts in a fresh folder of the workspace.
    private func withConsole(shell: any Shell = IOSSystemShell(),
                             _ body: (Console, URL) async throws -> Void) async throws {
        let name = "term-\(UUID().uuidString.prefix(8))"
        let folder = IOSSystemShell.workspace.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let console = Console(terminal: Terminal(shell: shell, diff: { _, _, _ in Changes(files: [], partial: false) }),
                              storage: nil, defaults: nil)
        console.enter(name)
        try #require(console.folder == name)
        try await body(console, folder)
    }
}
