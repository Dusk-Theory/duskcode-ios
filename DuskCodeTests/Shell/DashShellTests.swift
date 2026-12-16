// dash is the shell: every line goes to it through ios_system. These tests run lines through
// the real IOSSystemShell and check the shell language and a-Shell's commands.
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized)
struct DashShellTests {
    private let shell = IOSSystemShell()

    // MARK: The language

    @Test func pipesSubstitutionAndArithmetic() async throws {
        try await withFolder { folder in
            let sum = try await run("echo $((1+2)) | cat", in: folder)
            #expect(sum.stdout == "3\n", "\(sum.text)")
            let inner = try await run("echo \"[$(echo inner | tr a-z A-Z)]\"", in: folder)
            #expect(inner.stdout == "[INNER]\n", "\(inner.text)")
            let sorted = try await run("printf 'b\\na\\n' | sort | head -n 1", in: folder)
            #expect(sorted.stdout == "a\n", "\(sorted.text)")
        }
    }

    @Test func controlFlowAndExitStatus() async throws {
        try await withFolder { folder in
            #expect(try await run("for i in 1 2; do echo $i; done", in: folder).stdout == "1\n2\n")
            #expect(try await run("if false; then echo yes; else echo no; fi", in: folder).stdout == "no\n")
            let status = try await run("sh -c 'exit 3'; echo \"status $?\"; exit 5", in: folder)
            #expect(status.stdout == "status 3\n")
            #expect(status.code == 5)
            #expect(try await run("false", in: folder).code == 1)
        }
    }

    @Test func scriptsGetTheirArguments() async throws {
        try await withFolder { folder in
            try "echo \"$# [$1] [$2]\"\n".write(to: folder.appending(path: "args.sh"), atomically: true, encoding: .utf8)
            let result = try await run("sh args.sh 'one two' three", in: folder)
            #expect(result.stdout == "2 [one two] [three]\n", "\(result.text)")
        }
    }

    /// The folder a line ends in is the one the UI keeps; the next line starts there.
    @Test func cdIsWhatTheLineEndsIn() async throws {
        try await withFolder { folder in
            try FileManager.default.createDirectory(at: folder.appending(path: "sub"), withIntermediateDirectories: true)
            let moved = try await run("cd sub && pwd", in: folder)
            #expect(moved.code == 0)
            let relative = try #require(WorkingFolder.relative(folder, in: IOSSystemShell.workspace))
            #expect(moved.folder == relative + "/sub", "\(String(describing: moved.folder))")
            let stayed = try await run("cd sub; cd ..", in: folder)
            #expect(stayed.folder == relative)
        }
    }

    @Test func unknownCommandsFail() async throws {
        try await withFolder { folder in
            let missing = try await run("no-such-command-dusk", in: folder)
            #expect(missing.code == 127, "\(missing.text)")
        }
    }

    // MARK: a-Shell's commands

    @Test func aShellCommandsRun() async throws {
        try await withFolder { folder in
            let git = try await run("lg2 init repo > /dev/null && test -d repo/.git && echo ok", in: folder)
            #expect(git.stdout == "ok\n", "\(git.text)")
            #expect(try await run("echo '{\"a\":[1,2]}' | jq -c '.a'", in: folder).stdout == "[1,2]\n")
            let perl = try await run("perl -e 'use strict; print join(\",\", map { $_ * 2 } 1..3), \"\\n\"'", in: folder)
            #expect(perl.stdout == "2,4,6\n", "\(perl.text)")
            #expect(try await run("echo '2^10' | bc", in: folder).stdout == "1024\n")
            let nc = try await run("nc -h 2>&1; true", in: folder)
            #expect(nc.text.contains("usage") || nc.text.contains("Usage") || nc.text.contains("nc"), "\(nc.text)")
        }
    }

    @Test func pkgSearchesTheCatalog() async throws {
        try await withFolder { folder in
            let search = try await run("pkg search figlet", in: folder)
            // Offline, curl prints nothing: the line is not checked then.
            guard search.stdout.split(separator: "\n").count > 1 else { return }
            #expect(search.stdout.contains("figlet"), "\(search.text)")
        }
    }

    // MARK: Stop

    @Test func aLongCommandTimesOut() async throws {
        try await withFolder { folder in
            let start = Date()
            let slept = try await shell.run(ShellRequest(command: "sleep 30; echo after", cwd: folder, timeout: 1))
            #expect(slept.code == nil)
            #expect(!slept.stdout.contains("after"))
            #expect(Date().timeIntervalSince(start) < 10)
            #expect(try await run("echo next", in: folder).stdout == "next\n", "the shell works after a stop")
        }
    }

    /// This dash leaks a copy of a standard descriptor per redirection; the shell closes
    /// them after the line (DashRuntime.Leaks), or the app runs out of descriptors.
    @Test func redirectionsLeakNoDescriptors() async throws {
        try await withFolder { folder in
            _ = try await run("echo warm > out", in: folder)
            let before = openDescriptors()
            for _ in 0..<10 { _ = try await run("echo a > out; ls >/dev/null 2>&1; cat out | cat", in: folder) }
            #expect(openDescriptors() <= before + 2)
        }
    }

    private func openDescriptors() -> Int {
        (0..<getdtablesize()).filter { fcntl($0, F_GETFD) != -1 }.count
    }

    @Test func aLoopOfBuiltinsTimesOut() async throws {
        try await withFolder { folder in
            let start = Date()
            let looped = try await shell.run(ShellRequest(command: "while true; do :; done", cwd: folder, timeout: 1))
            #expect(looped.code == nil)
            #expect(Date().timeIntervalSince(start) < 10)
            #expect(try await run("echo next", in: folder).stdout == "next\n", "the shell works after a stop")
        }
    }

    // MARK: Output

    /// Output past the limit does not stop the command: the result keeps its head and tail.
    @Test func longOutputIsShortenedNotStopped() async throws {
        try await withFolder { folder in
            let result = try await shell.run(ShellRequest(
                command: "i=0; while [ $i -lt 3000 ]; do echo line$i; i=$((i+1)); done; echo done",
                cwd: folder, timeout: 60, outputLimit: 2000))
            #expect(result.code == 0)
            #expect(result.stdout.hasSuffix("line2999\ndone\n"))
            #expect(result.text.count < 2200)
            #expect(result.stdout.hasPrefix("line0\nline1\n"))
            #expect(result.text.contains("line0\nline1\n"))
            #expect(result.text.hasSuffix("done\n"))
            #expect(result.text.contains("…"))
        }
    }

    // MARK: Helpers

    private func run(_ command: String, in folder: URL) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 30))
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-dash-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
}
