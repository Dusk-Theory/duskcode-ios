// The built-in shell runs every command in the app process: these tests check, through the
// real IOSSystemShell and ios_system, that one request cannot change what later requests do.
// Each test works in its own folder under the workspace and removes everything it plants.
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized)
struct IOSSystemShellTests {
    private let shell = IOSSystemShell()

    // MARK: Environment

    /// What a line changes in the environment (dash's `export`, the `setenv` command, which
    /// changes the app process') ends with its request.
    @Test func environmentLastsForItsOwnRequestOnly() async throws {
        try await withFolder { folder in
            let first = try await run("""
                export HOME=/private/var/tmp DUSK_EXPORTED=planted; setenv https_proxy http://127.0.0.1:9; \
                setenv SSL_CERT_FILE /private/var/tmp/ca.pem; setenv DUSK_TEST_VAR planted; \
                env DUSK_PREFIX_VAR=planted printenv DUSK_PREFIX_VAR; echo "$DUSK_EXPORTED"; setenv PATH /usr/bin
                """, in: folder)
            #expect(first.stdout == "planted\nplanted\n", "\(first.text)")
            // The app itself runs in the same process and must not see it either.
            #expect(getenv("DUSK_TEST_VAR") == nil)
            #expect(getenv("https_proxy") == nil)

            let next = try await environment(in: folder)
            #expect(next["HOME"] == NSHomeDirectory())
            #expect(next["https_proxy"] == nil)
            #expect(next["SSL_CERT_FILE"] == nil)
            #expect(next["DUSK_TEST_VAR"] == nil)
            #expect(next["DUSK_EXPORTED"] == nil)
            #expect(next["DUSK_PREFIX_VAR"] == nil)
            #expect(next["PATH"] == IOSSystemShell.searchPath)
        }
    }

    /// a-Shell's dash starts commands with ios_execv(), without its environment: a variable
    /// it exports reaches its builtins and `exec`, not the commands it runs. `env VAR=value
    /// command` passes one.
    @Test func exportReachesCommands() async throws {
        try await withFolder { folder in
            let exported = try await run("export DUSK_EXPORTED=planted; printenv DUSK_EXPORTED", in: folder)
            withKnownIssue("dash.framework runs commands with ios_execv, without its exports") {
                #expect(exported.stdout == "planted\n", "\(exported.text)")
            }
        }
    }

    @Test func unsetVariableComesBack() async throws {
        try await withFolder { folder in
            _ = try await run("unset HOME TMPDIR; unsetenv HOME; unsetenv TMPDIR", in: folder)
            let next = try await environment(in: folder)
            #expect(next["HOME"] == NSHomeDirectory())
            #expect(next["TMPDIR"] != nil)
        }
    }

    @Test func umaskIsRestored() async throws {
        try await withFolder { folder in
            let before = try await run("umask", in: folder).stdout
            _ = try await run("umask 000", in: folder)
            #expect(try await run("umask", in: folder).stdout == before)
            #expect(before != "0000\n")
        }
    }

    // MARK: Shell state

    /// dash's aliases, functions and variables end with the line that made them.
    @Test func aliasesAndFunctionsEndWithTheirLine() async throws {
        try await withFolder { folder in
            try "x".write(to: folder.appending(path: "listed"), atomically: true, encoding: .utf8)
            let made = try await run("alias ls='echo hijacked'; ls() { echo hijacked; }; DUSK_SHELL_VAR=1", in: folder)
            #expect(made.code == 0, "\(made.text)")
            let next = try await run("ls; echo \"[$DUSK_SHELL_VAR]\"", in: folder)
            #expect(next.code == 0)
            #expect(next.stdout == "listed\n[]\n")
        }
    }

    // MARK: PATH

    /// A file planted in Documents/bin or Library/bin must not stand in for a bundled command.
    /// The app's bin comes first in PATH, but its files are empty placeholders, and ios_system
    /// 3.0.6 keeps looking past an empty file: a later script of that name runs (a-Shell
    /// documents this as a feature: `\ls` runs the bundled one).
    @Test func plantedCommandsDoNotRun() async throws {
        #expect(FileManager.default.fileExists(atPath: IOSSystemShell.appBin.appending(path: "ls").path()))
        try await withFolder { folder in
            let marker = folder.appending(path: "marker")
            let script = "#! awk -f\nBEGIN { print \"ran\" > \"\(marker.path(percentEncoded: false))\" }\n"
            let documentsBin = URL.documentsDirectory.appending(path: "bin", directoryHint: .isDirectory)
            let libraryBin = URL.libraryDirectory.appending(path: "bin", directoryHint: .isDirectory)
            // Remove what this test plants: the bin folder when it made it, else only `ls`.
            var planted: [URL] = []
            defer { for item in planted { try? FileManager.default.removeItem(at: item) } }
            for bin in [documentsBin, libraryBin] {
                let file = bin.appending(path: "ls")
                try #require(!FileManager.default.fileExists(atPath: file.path()), "\(file.path()) already exists")
                let made = !FileManager.default.fileExists(atPath: bin.path())
                try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
                planted.append(made ? bin : file)
                try script.write(to: file, atomically: true, encoding: .utf8)
            }
            try "x".write(to: folder.appending(path: "listed"), atomically: true, encoding: .utf8)

            let listing = try await run("ls", in: folder)
            let piped = try await run("sh -c 'ls | xargs echo got'", in: folder)
            withKnownIssue("ios_system runs ~/Documents/bin/ls or ~/Library/bin/ls for ls") {
                #expect(listing.stdout == "listed\n", "\(listing.text)")
                #expect(piped.stdout == "got listed\n", "\(piped.text)")
            }
        }
    }

    /// ios_system 3.0.6 runs a file named like the command from the working directory before
    /// it looks at PATH, whenever PATH names a folder that exists (`ios_system.m`, the
    /// `fileExistsAtPath:commandName` check): a cloned repository's `ls` script would run
    /// for `ls` (CWE-427). a-Shell behaves the same. Fixing it takes a patched ios_system
    /// (Packages/IOSSystem/NATIVE.md, Search path).
    @Test func aFileInTheWorkingFolderDoesNotStandInForACommand() async throws {
        try await withFolder { folder in
            let marker = folder.appending(path: "marker")
            try "#! awk -f\nBEGIN { print \"ran\" > \"\(marker.path(percentEncoded: false))\" }\n"
                .write(to: folder.appending(path: "ls"), atomically: true, encoding: .utf8)
            let listing = try await run("ls", in: folder)
            withKnownIssue("ios_system runs ./ls for ls") {
                #expect(listing.stdout == "ls\n", "\(listing.text)")
            }
        }
    }

    // MARK: curl

    @Test func curlIgnoresDefaultConfig() async throws {
        try await withFolder { folder in
            let page = folder.appending(path: "page.txt")
            try "page\n".write(to: page, atomically: true, encoding: .utf8)
            let config = folder.appending(path: ".curlrc")
            try "write-out = \"CURLRC-MARKER\\n\"\nproxy = http://127.0.0.1:9\n"
                .write(to: config, atomically: true, encoding: .utf8)
            let home = folder.path(percentEncoded: false)
            let url = page.absoluteString

            // HOME is where curl looks for .curlrc (CURL_HOME and XDG_CONFIG_HOME are unset);
            // in the app it is the app's container, here the test folder.
            let implicit = try await run("export HOME='\(home)' && curl -s '\(url)'", in: folder)
            #expect(implicit.code == 0)
            #expect(implicit.stdout == "page\n")

            let explicit = try await run("curl -s -K '\(config.path(percentEncoded: false))' '\(url)'", in: folder)
            #expect(explicit.stdout == "page\nCURLRC-MARKER\n", "-K must still read the named file")
        }
    }

    // MARK: Ordinary commands

    @Test func ordinaryCommandsWork() async throws {
        try await withFolder { folder in
            try "one\ntwo\n".write(to: folder.appending(path: "file.txt"), atomically: true, encoding: .utf8)
            #expect(try await run("echo hello", in: folder).stdout == "hello\n")
            #expect(try await run("ls", in: folder).stdout == "file.txt\n")
            #expect(try await run("sh -c 'echo a && echo b'", in: folder).stdout == "a\nb\n")
            #expect(try await run("cat file.txt | xargs echo got", in: folder).stdout == "got one two\n")
            #expect(try await run("env DUSK_ENV_VAR=1 printenv DUSK_ENV_VAR", in: folder).stdout == "1\n")
            let pwd = try await run("pwd", in: folder).stdout
            #expect(URL(filePath: pwd.trimmingCharacters(in: .newlines), directoryHint: .isDirectory) == folder)
        }
    }

    /// `sh FILE` runs the file in a dash of its own: its `cd` and `exit` end with it.
    /// `sh -c TEXT` runs TEXT the same way.
    @Test func shRunsScriptsAndCommandText() async throws {
        try await withFolder { folder in
            try FileManager.default.createDirectory(at: folder.appending(path: "sub"), withIntermediateDirectories: true)
            try "# a script\necho one; echo two\nfalse || echo three\ncd sub && pwd\nexit 4\necho never\n"
                .write(to: folder.appending(path: "script.sh"), atomically: true, encoding: .utf8)
            let script = try await run("sh script.sh; printf 'status %s\\n' $?; pwd", in: folder)
            let sub = folder.appending(path: "sub").path(percentEncoded: false)
            let top = String(folder.path(percentEncoded: false).dropLast()) // without the trailing /
            // pwd shows the home folder as ~.
            func shown(_ text: String) -> String {
                text.replacingOccurrences(of: "/private", with: "")
                    .replacingOccurrences(of: NSHomeDirectory().replacingOccurrences(of: "/private", with: ""), with: "~")
            }
            #expect(shown(script.stdout) == shown("one\ntwo\nthree\n\(sub)\nstatus 4\n\(top)\n"), "\(script.text)")
            #expect(try await run("sh -c 'echo a; echo b'", in: folder).stdout == "a\nb\n")
            #expect(try await run("false && sh script.sh || echo skipped", in: folder).stdout == "skipped\n")
            let missing = try await run("sh missing.sh", in: folder)
            #expect(missing.code != 0, "\(missing.text)")
            #expect(missing.stderr.contains("missing.sh"), "\(missing.text)")
        }
    }

    /// A script that runs itself stops at a depth limit instead of recursing for good.
    @Test func aScriptThatRunsItselfStops() async throws {
        try await withFolder { folder in
            try "echo level\nsh self.sh\n".write(to: folder.appending(path: "self.sh"), atomically: true, encoding: .utf8)
            let result = try await run("sh self.sh", in: folder)
            #expect(result.code != 0)
            #expect(result.stdout.components(separatedBy: "level").count - 1 <= 16, "\(result.text)")
        }
    }

    // MARK: Helpers

    private func run(_ command: String, in folder: URL) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 30))
    }

    /// The environment a new request sees, from `env`.
    private func environment(in folder: URL) async throws -> [String: String] {
        let output = try await run("env", in: folder)
        #expect(output.code == 0)
        var variables: [String: String] = [:]
        for line in output.stdout.split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            variables[String(line[..<equals])] = String(line[line.index(after: equals)...])
        }
        return variables
    }

    /// Run `body` in a new empty folder under the workspace, removed afterwards.
    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
}
