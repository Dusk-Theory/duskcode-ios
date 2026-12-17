// dash is the shell: every line goes to it through ios_system. These tests run lines through
// the real IOSSystemShell and check the shell language and a-Shell's commands.
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized, .oneShellTestAtATime)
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
            // tr ended without an exit status, which ios_system reports as 130 (cancelled).
            let translated = try await run("echo two | tr a-z A-Z; echo $?", in: folder)
            #expect(translated.stdout == "TWO\n0\n", "\(translated.text)")
        }
    }

    /// A command that never starts (not found) still releases what its redirections opened:
    /// the streams left open kept the line's output open, and the line never ended.
    @Test func aCommandThatDoesNotStartReleasesItsRedirections() async throws {
        try await withFolder { folder in
            let missing = try await run("dusk-missing-1 2>&1; dusk-missing-2 2>&1; echo end", in: folder)
            #expect(missing.code == 0, "\(missing.text)")
            #expect(missing.stdout.hasSuffix("end\n"), "\(missing.text)")
            let piped = try await run("dusk-missing | cat; echo \"status $?\"", in: folder)
            #expect(piped.code == 0, "\(piped.text)")
            #expect(piped.stdout == "status 0\n", "\(piped.text)")
            let failed = try await run("echo a 2>&1 > /nonexistent/x; echo end", in: folder)
            #expect(failed.stdout == "end\n", "\(failed.text)")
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

    /// The app runs no WebAssembly: there is no wasm or wasm3 command, and a module is not
    /// run by path or through its signature.
    @Test func webAssemblyDoesNotRun() async throws {
        try await withFolder { folder in
            try #require(Data(base64Encoded: Self.wasiModule)).write(to: folder.appending(path: "hello.wasm"))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "hello.wasm").path())
            for line in ["wasm3 hello.wasm", "wasm hello.wasm", "./hello.wasm"] {
                let ran = try await run(line, in: folder)
                #expect(!ran.stdout.contains("wasm ok"), "\(line): \(ran.text)")
                #expect(ran.code != 0 && ran.code != 3, "\(line): \(ran.text)")
            }
            #expect(try await run("echo next", in: folder).stdout == "next\n")
        }
    }

    /// pkg's packages that are scripts still install and run: checkbashisms is a Perl script.
    @Test func pkgInstallsAScriptPackage() async throws {
        try await withFolder { folder in
            let installed = try await run("pkg install checkbashisms", in: folder)
            // Offline, pkg finds no package: the rest is not checked then.
            guard installed.stdout.contains("Done") else { return }
            try "#!/bin/sh\nif [[ -n x ]]; then echo y; fi\n".write(to: folder.appending(path: "b.sh"), atomically: true, encoding: .utf8)
            let checked = try await run("checkbashisms b.sh", in: folder)
            _ = try await run("pkg remove checkbashisms", in: folder)
            #expect(checked.stderr.contains("possible bashism"), "\(checked.text)")
            #expect(checked.code == 1, "\(checked.text)")
        }
    }

    /// Smoke test of one dash line: `export` reaches pkg and the command it installs, pkg
    /// installs from a local catalog (PKG_SERVER, no network) into ~/Documents/bin, the
    /// command then runs by name, and a script of the working folder only as `./x`.
    @Test func oneLineExportsInstallsAndRunsByPath() async throws {
        let name = "dusksmoke\(UUID().uuidString.prefix(8).lowercased())"
        let documents = URL.documentsDirectory
        defer {
            try? FileManager.default.removeItem(at: documents.appending(path: "bin/\(name)"))
            try? FileManager.default.removeItem(at: documents.appending(path: ".pkg/\(name)"))
        }
        try await withFolder { folder in
            let catalog = folder.appending(path: "catalog", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: catalog.appending(path: "packages"), withIntermediateDirectories: true)
            try "\(name)\n".write(to: catalog.appending(path: "list"), atomically: true, encoding: .utf8)
            try """
                mkdir -p ~/Documents/bin ~/Documents/.pkg
                printf '#!/bin/sh\\necho "installed:$DUSK_SMOKE"\\n' > ~/Documents/bin/\(name)
                chmod +x ~/Documents/bin/\(name)
                echo "rm -f ~/Documents/bin/\(name)" > ~/Documents/.pkg/\(name)

                """.write(to: catalog.appending(path: "packages/\(name)"), atomically: true, encoding: .utf8)
            try "#!/bin/sh\necho \"local:$DUSK_SMOKE\"\n".write(to: folder.appending(path: "x"), atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "x").path())

            let line = "export DUSK_SMOKE=ok PKG_SERVER=file://\(catalog.path(percentEncoded: false)) && "
                + "pkg install \(name) && \(name) && ./x && pkg list && x; echo \"bare x: $?\""
            let ran = try await run(line, in: folder)
            let lines = ran.stdout.split(separator: "\n").map(String.init)
            #expect(lines.contains("Done"), "\(ran.text)")
            #expect(lines.contains("installed:ok"), "\(ran.text)")
            #expect(lines.contains("local:ok"), "\(ran.text)")
            #expect(lines.contains(name), "pkg list: \(ran.text)")
            #expect(lines.last == "bare x: 127", "\(ran.text)")
        }
    }

    /// make and xargs start `sh -c` themselves; their output reaches the line.
    @Test func makeAndXargsKeepTheirOutput() async throws {
        try await withFolder { folder in
            try "all: two\n\techo one\ntwo:\n\techo two | tr a-z A-Z\n".write(
                to: folder.appending(path: "Makefile"), atomically: true, encoding: .utf8)
            let made = try await run("make", in: folder)
            #expect(made.stdout == "echo two | tr a-z A-Z\nTWO\necho one\none\n", "\(made.text)")
            #expect(made.code == 0)
            let xargs = try await run("printf 'a\\nb\\n' | xargs -n 1 sh -c 'echo got $0' | sort", in: folder)
            #expect(xargs.stdout == "got a\ngot b\n", "\(xargs.text)")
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

    /// a-Shell's release dash leaked a copy of a standard descriptor per redirection, until the
    /// app ran out of them; dash_iOS closes the descriptors it saves.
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

    /// A WASI module (hand-assembled) that writes "wasm ok\n" with fd_write, then calls
    /// proc_exit(3).
    private static let wasiModule = """
        AGFzbQEAAAABEANgBH9/f38Bf2AAAGABfwACRgIWd2FzaV9zbmFwc2hvdF9wcmV2aWV3MQhmZF93cml0ZQAAFndhc2lf\
        c25hcHNob3RfcHJldmlldzEJcHJvY19leGl0AAIDAgEBBQMBAAEHEwIGbWVtb3J5AgAGX3N0YXJ0AAIKIQEfAEEAQRA2\
        AgBBBEEINgIAQQFBAEEBQSAQABpBAxABCwsOAQBBEAsId2FzbSBvawo=
        """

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
