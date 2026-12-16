import Foundation
import Testing
@testable import DuskShell

@Suite struct TerminalTextTests {
    @Test func remainderFindsNotesAroundTheStreamedText() {
        #expect(TerminalText.remainder("out", after: "out") == "")
        #expect(TerminalText.remainder("Timed out\nout", after: "out") == "Timed out")
        #expect(TerminalText.remainder("ou\n[limit]", after: "out") == "\n[limit]")
        #expect(TerminalText.remainder("all", after: "") == "all")
    }

    @Test func promptIsColouredAndMeasured() {
        let prompt = TerminalText.prompt(user: true, folder: "proj")
        #expect(prompt.text == "\u{1B}[1;32muser@duskcode\u{1B}[0m \u{1B}[1;34m~/proj\u{1B}[0m $ ")
        #expect(prompt.width == "user@duskcode ~/proj $ ".count)
        #expect(TerminalText.prompt(user: false, folder: "").text.hasPrefix("\u{1B}[1;35magent@duskcode"))
    }

    @Test func commandLineAndFolderCarryNoEscapes() {
        let line = TerminalText.commandLine("echo \u{1B}]0;x\u{7}hi\nls", user: false, folder: "a\u{1B}[2Jb")
        #expect(line.hasSuffix("echo hi\r\nls\r\n"))
        #expect(!line.contains("\u{1B}[2J"))
        #expect(!line.contains("\u{1B}]"))
    }

    @Test func endingsAndLineFeeds() {
        #expect(TerminalText.ending(.exited(0)) == "")
        #expect(TerminalText.ending(.exited(2)) == "\u{1B}[31m[exit 2]\u{1B}[0m\r\n")
        #expect(TerminalText.ending(.stopped) == "\u{1B}[31m^C\u{1B}[0m\r\n")
        #expect(TerminalText.ending(.failed) == "")
        #expect(TerminalText.crlf("a\nb\r\nc") == "a\r\nb\r\nc")
        #expect(TerminalText.crlf(Array("a\nb".utf8)) == Array("a\r\nb".utf8))
    }

    @Test func alertIsARedLineOfPlainText() {
        #expect(TerminalText.alert("Commands are off") == "\u{1B}[31mCommands are off\u{1B}[0m\n")
        #expect(TerminalText.alert("a\u{1B}[2Jb\nc") == "\u{1B}[31mab c\u{1B}[0m\n", "one line, no escapes of its own")
    }

    @Test func safeOutputKeepsColoursAndDropsEverythingElse() {
        var output = SafeOutput()
        let hostile = "\u{1B}[31mred\u{1B}[0m \u{1B}]52;c;cHduZWQ=\u{7}\u{1B}[2J\u{1B}[6n\u{1B}]8;;https://e.invalid\u{1B}\\x\u{1B}]8;;\u{1B}\\\nnext"
        let first = output.feed(Data(hostile.utf8))
        #expect(first == "\u{1B}[0;31mred\u{1B}[0m x\r\n")
        #expect(output.finish() == "next\r\n")
        #expect(output.finish() == "")
        var bright = SafeOutput()
        #expect(bright.feed("\u{1B}[1;92;48;5;200mz\n") == "\u{1B}[0;1;92;48;5;200mz\u{1B}[0m\r\n")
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

    @Test func letsSSHRunARemoteCommand() {
        let allowed = [
            "ssh host uptime", "ssh user@host 'ls -la /srv'", "ssh -p 2222 host ls", "ssh -p2222 host ls",
            "ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=accept-new host 'df -h'",
            "ssh -l deploy -J bastion -F cfg host -- systemctl status nginx", "ssh -vT git@github.com uptime",
            "ssh -N -L 8080:localhost:80 host", "ssh -T git@github.com", "ssh -T host", "ssh -W db:5432 bastion", "ssh -O check host", "ssh -V", "ssh -Q cipher",
            "ssh -b 10.0.0.2 -c aes128-ctr -D 1080 -E log -e none -I lib -m hmac-sha2-256 -R 9000:x:22 -S sock -w 0 host w",
            "scp -P 2222 a.txt host:/tmp/", "sftp -b batch.txt host", "sftp -P 2222 -b - host",
            "A=1 ssh host 'cat log' | grep error",
        ]
        for line in allowed { #expect(InteractiveCommand.refusal(line) == nil, "\(line)") }
    }

    @Test func refusesALoginShellAndAnSFTPPrompt() {
        let shell = InteractiveCommand.Refusal(program: "ssh", kind: .remoteShell)
        // A value-taking option's value is never mistaken for the destination or a command.
        for line in ["ssh host", "ssh -p 22 host", "ssh -i key -o User=x -l me host", "ssh -vp 22 host",
                     "/usr/bin/ssh -t host", "ls && ssh -J jump host", "ssh -p2222 -l me host"] {
            #expect(InteractiveCommand.refusal(line) == shell, "\(line)")
        }
        #expect(InteractiveCommand.refusal("sftp host") == .init(program: "sftp", kind: .sftp))
        #expect(InteractiveCommand.refusal("sftp -P 2222 -i key host") == .init(program: "sftp", kind: .sftp))
        #expect(InteractiveCommand.refusal("less log") == .init(program: "less", kind: .screen))
        #expect(InteractiveCommand.refusal("node") == .init(program: "node", kind: .repl))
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
