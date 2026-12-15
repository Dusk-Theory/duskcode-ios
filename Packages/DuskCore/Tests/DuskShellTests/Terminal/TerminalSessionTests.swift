import Foundation
import Testing
@testable import DuskShell

@Suite struct TerminalSessionTests {
    @Test func streamsIntoTheBlockAndAddsOnlyWhatTheResultAdds() {
        var session = TerminalSession()
        let id = session.begin("ls", source: .user, folder: "")
        session.append(Data("a\nb".utf8), to: id)
        #expect(session.block(id)?.lines.map(\.text) == ["a"])
        #expect(session.block(id)?.tail.text == "b")
        session.finish(id, status: .failed, final: "Timed out\na\nb")
        let block = session.block(id)
        #expect(block?.lines.map(\.text) == ["a", "b", "Timed out"])
        #expect(block?.status == .failed)
    }

    @Test func remainderFindsNotesAroundTheStreamedText() {
        #expect(TerminalSession.remainder("out", after: "out") == "")
        #expect(TerminalSession.remainder("Timed out\nout", after: "out") == "Timed out")
        #expect(TerminalSession.remainder("ou\n[limit]", after: "out") == "\n[limit]")
        #expect(TerminalSession.remainder("all", after: "") == "all")
    }

    @Test func keepsTheScrollbackCap() {
        var session = TerminalSession(limit: 10)
        let first = session.begin("a", source: .agent, folder: "")
        session.append(String(repeating: "x\n", count: 6), to: first)
        session.finish(first, status: .exited(0))
        let second = session.begin("b", source: .user, folder: "p")
        session.append(String(repeating: "y\n", count: 6), to: second)
        session.finish(second, status: .exited(1))
        #expect(session.lineCount <= 10)
        #expect(session.blocks.last?.lines.count == 6)
        #expect(session.blocks.first?.trimmed == true || session.blocks.count == 1)
    }

    @Test func clearKeepsRunningBlocks() {
        var session = TerminalSession()
        let done = session.begin("a", source: .user, folder: "")
        session.finish(done, status: .exited(0))
        let running = session.begin("b", source: .agent, folder: "")
        session.clear()
        #expect(session.blocks.map(\.id) == [running])
    }

    @Test func commandTextIsPlain() {
        var session = TerminalSession()
        let id = session.begin("echo \u{1B}]0;x\u{7}hi", source: .agent, folder: "")
        #expect(session.block(id)?.command == "echo hi")
    }
}

@Suite struct CommandHistoryTests {
    @Test func recordsSkipsAndCaps() {
        var history = CommandHistory()
        history.record("ls")
        history.record("ls")
        history.record(" export TOKEN=secret")
        history.record("   ")
        #expect(history.entries == ["ls"])
        for index in 0..<(CommandHistory.capacity + 5) { history.record("c\(index)") }
        #expect(history.entries.count == CommandHistory.capacity)
        #expect(history.entries.last == "c\(CommandHistory.capacity + 4)")
    }

    @Test func recallsAndGivesTheDraftBack() {
        var history = CommandHistory(entries: ["a", "b"])
        #expect(history.previous("dra") == "b")
        #expect(history.previous("b") == "a")
        #expect(history.previous("a") == nil)
        #expect(history.next() == "b")
        #expect(history.next() == "dra")
        #expect(history.next() == nil)
    }

    @Test func savesAndClears() throws {
        let folder = try TemporaryFolder()
        let file = CommandHistoryFile(url: folder.url.appending(path: "h/history.json"))
        try file.save(CommandHistory(entries: ["pwd", "ls -la"]))
        #expect(file.load().entries == ["pwd", "ls -la"])
        let excluded = try file.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
        try file.save(CommandHistory())
        #expect(file.load().entries.isEmpty)
    }
}

@Suite struct TerminalCommandTests {
    @Test func spotsInteractivePrograms() {
        #expect(InteractiveCommand.program("vim notes.txt") == "vim")
        #expect(InteractiveCommand.program("python3") == "python3")
        #expect(InteractiveCommand.program("python3 run.py") == nil)
        // Across lists and pipes, after variable assignments, by the program's last path part.
        #expect(InteractiveCommand.program("A=1 ls -la | grep x && cat 'a|b'; /usr/bin/less notes") == "less")
        #expect(InteractiveCommand.program("echo 'vim' | wc -l") == nil)
    }

    @Test func keepsTheWorkingFolderInsideTheWorkspace() throws {
        let folder = try TemporaryFolder()
        try folder.make("ws/proj/src")
        let workspace = folder.url.appending(path: "ws", directoryHint: .isDirectory)
        #expect(WorkingFolder.relative(workspace.appending(path: "proj/src"), in: workspace) == "proj/src")
        #expect(WorkingFolder.relative(workspace, in: workspace) == "")
        #expect(WorkingFolder.relative(folder.url, in: workspace) == nil)
        #expect(WorkingFolder.relative(workspace.appending(path: "proj/../.."), in: workspace) == nil)
    }

    @Test func completesFileNames() throws {
        let folder = try TemporaryFolder()
        try folder.write("ws/readme.md", "")
        try folder.write("ws/run.sh", "")
        try folder.make("ws/src")
        let workspace = folder.url.appending(path: "ws", directoryHint: .isDirectory)
        let single = Completion.complete("cat s", folder: workspace, workspace: workspace, commands: [])
        #expect(single.line == "cat src/")
        let ambiguous = Completion.complete("cat r", folder: workspace, workspace: workspace, commands: [])
        #expect(ambiguous.line == "cat r")
        #expect(ambiguous.candidates == ["readme.md", "run.sh"])
        #expect(Completion.complete("gr", folder: workspace, workspace: workspace, commands: ["grep"]).line == "grep ")
    }
}
