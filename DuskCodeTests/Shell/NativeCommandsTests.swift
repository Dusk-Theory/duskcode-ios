// The commands built from source by scripts/build-native.sh, run through the real
// IOSSystemShell: their non-interactive forms work, work again on a second run (each run
// starts from fresh data, ios_program.c), and what would start a local program fails closed.
// Each test works in its own folder under the workspace and removes everything it plants.
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized)
struct NativeCommandsTests {
    private let shell = IOSSystemShell()

    // MARK: OpenSSH

    @Test func sshReportsItsVersionTwice() async throws {
        try await withFolder { folder in
            for _ in 0..<2 {
                let output = try await run("ssh -V", in: folder)
                #expect(output.code == 0)
                #expect(output.stderr.hasPrefix("OpenSSH_10.6p2, OpenSSL 3.5.10"))
            }
        }
    }

    @Test func sshKeygenMakesKeysAgainAndAgain() async throws {
        try await withFolder { folder in
            for name in ["first", "second"] {
                let output = try await run("ssh-keygen -q -t ed25519 -N '' -C \(name) -f \(name)", in: folder)
                #expect(output.code == 0, "\(output.text)")
                let key = try String(contentsOf: folder.appending(path: "\(name).pub"), encoding: .utf8)
                #expect(key.hasPrefix("ssh-ed25519 "))
                #expect(key.hasSuffix(" \(name)\n"))
            }
            let fingerprint = try await run("ssh-keygen -l -f second.pub", in: folder)
            #expect(fingerprint.stdout.contains("SHA256:"))
            #expect(fingerprint.stdout.hasSuffix("second (ED25519)\n"))
        }
    }

    /// At the terminal (with the keyboard as its tty) ssh-keygen makes a key: the way the user
    /// sets one up, since the model cannot write `.ssh`. It does not ask for a passphrase
    /// there (its stdin is a pipe, so OpenSSH takes the passphrase as empty), the same key
    /// `-N ''` makes.
    @Test func sshKeygenMakesAKeyAtTheTerminal() async throws {
        try await withFolder { folder in
            let input = ShellInput()
            input.send(Array("\n\n".utf8))
            let output = try await shell.run(ShellRequest(command: "ssh-keygen -t ed25519 -C typed -f typed", cwd: folder,
                                                          timeout: 20, input: input)) { _ in }
            #expect(output.code == 0)
            let key = try String(contentsOf: folder.appending(path: "typed.pub"), encoding: .utf8)
            #expect(key.hasPrefix("ssh-ed25519 ") && key.hasSuffix(" typed\n"))
        }
    }

    @Test func sshNeverStartsALocalProgram() async throws {
        try await withFolder { folder in
            let marker = folder.appending(path: "marker").path(percentEncoded: false)
            let config = """
                Host proxied
                  HostName 127.0.0.1
                  ProxyCommand touch \(marker)
                Host local
                  HostName 127.0.0.1
                  Port 1
                  PermitLocalCommand yes
                  LocalCommand touch \(marker)
                """
            try config.write(to: folder.appending(path: "config"), atomically: true, encoding: .utf8)
            let proxied = try await run("ssh -F config -o BatchMode=yes proxied true", in: folder)
            #expect(proxied.code == 255)
            #expect(proxied.stderr.contains("Function not implemented"))
            let local = try await run("ssh -F config -o BatchMode=yes local true", in: folder)
            #expect(local.code == 255)
            #expect(!FileManager.default.fileExists(atPath: marker), "ssh ran a local program")

            // scp copies between local paths with cp, and runs nothing but ssh.
            try "x".write(to: folder.appending(path: "a"), atomically: true, encoding: .utf8)
            let copy = try await run("scp a b", in: folder)
            #expect(copy.code != 0)
            #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "b").path()))
            let program = try await run("scp -S \(marker) a 127.0.0.1:b", in: folder)
            #expect(program.code != 0)
            #expect(!FileManager.default.fileExists(atPath: marker))
        }
    }

    /// A planted config or the command's own `-o` cannot turn host-key checking off: the
    /// options SSHClients puts first win (`ssh -G` prints what a connection would use).
    @Test func sshKeepsCheckingHostKeysWhateverTheConfigSays() async throws {
        try await withFolder { folder in
            let config = """
                Host *
                  StrictHostKeyChecking no
                  UserKnownHostsFile /dev/null
                  GlobalKnownHostsFile /dev/null
                  VerifyHostKeyDNS yes
                """
            try config.write(to: folder.appending(path: "config"), atomically: true, encoding: .utf8)
            for command in ["ssh -F config -G example.com",
                            "ssh -F config -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -G example.com"] {
                let output = try await run(command, in: folder)
                #expect(output.code == 0, "\(output.text)")
                let lines = Set(output.stdout.split(separator: "\n").map(String.init))
                #expect(lines.contains("stricthostkeychecking accept-new"), "\(command)")
                #expect(lines.contains("batchmode yes"), "\(command)")
                #expect(lines.contains("verifyhostkeydns false"), "\(command)")
                let user = lines.first { $0.hasPrefix("userknownhostsfile ") } ?? ""
                #expect(user.contains("/.ssh/known_hosts "), "\(user)")
                #expect(!output.stdout.contains("/dev/null"), "\(command)")
            }
        }
    }

    @Test func scpAndSftpRunThroughTheirEntryPoints() async throws {
        try await withFolder { folder in
            for (command, usage) in [("scp", "usage: scp"), ("sftp", "usage: sftp")] {
                let output = try await run(command, in: folder)
                #expect(output.code == 1, "\(output.text)")
                #expect(output.stderr.contains(usage), "\(output.text)")
            }
        }
    }

    @Test func thePinnedOptionsComeRightAfterTheName() {
        let words = SSHClients.arguments(["scp", "-o", "StrictHostKeyChecking=no", "a", "host:b"],
                                         pinned: SSHClients.pinnedOptions)
        #expect(words.first == "scp")
        #expect(Array(words.dropFirst().prefix(SSHClients.pinnedOptions.count)) == SSHClients.pinnedOptions)
        #expect(words.suffix(4) == ["-o", "StrictHostKeyChecking=no", "a", "host:b"])
        #expect(SSHClients.pinnedOptions.contains("StrictHostKeyChecking=accept-new"))
        #expect(SSHClients.options(for: .ssh, terminal: true, canAsk: true) == SSHClients.pinnedOptions)
        #expect(SSHClients.options(for: .ssh, terminal: false, canAsk: false).suffix(5)
            == ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-T"])
        #expect(SSHClients.options(for: .scp, terminal: false, canAsk: false).suffix(4)
            == ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15"])
        #expect(!SSHClients.options(for: .sftp, terminal: false, canAsk: false).contains("-T"))
        // Someone can answer: the agent's command may ask for a password (`SSHPromptBroker`).
        #expect(SSHClients.options(for: .ssh, terminal: false, canAsk: true)
            == SSHClients.pinnedOptions + ["-o", "ConnectTimeout=15", "-T"])
        #expect(!SSHClients.options(for: .sftp, terminal: false, canAsk: true).contains("BatchMode=yes"))
        #expect(SSHClients.arguments([String](), pinned: SSHClients.pinnedOptions).isEmpty)
    }

    // MARK: Lua

    @Test func luaRunsAgainAndAgain() async throws {
        try await withFolder { folder in
            for _ in 0..<2 {
                let output = try await run("lua -e 'print(1+1)'", in: folder)
                #expect(output.code == 0)
                #expect(output.stdout == "2\n")
            }
            let exit = try await run("lua -e 'os.exit(3)'", in: folder)
            #expect(exit.code == 3)
        }
    }

    @Test func luacCompilesForLua() async throws {
        try await withFolder { folder in
            try "print(('ok'):rep(2, ' '), ...)\n".write(
                to: folder.appending(path: "hello.lua"), atomically: true, encoding: .utf8)
            for _ in 0..<2 {
                let compile = try await run("luac -s -o hello.luac hello.lua", in: folder)
                #expect(compile.code == 0, "\(compile.text)")
                let output = try await run("lua hello.luac there", in: folder)
                #expect(output.stdout == "ok ok\tthere\n")
            }
        }
    }

    @Test func luaNeverStartsAProgram() async throws {
        try await withFolder { folder in
            let script = """
                print(os.execute())
                print(pcall(io.popen, "true"))
                print(package.loadlib("x", "y"))
                """
            try script.write(to: folder.appending(path: "run.lua"), atomically: true, encoding: .utf8)
            let output = try await run("lua run.lua", in: folder)
            #expect(output.code == 0, "\(output.text)")
            let lines = output.stdout.split(separator: "\n")
            #expect(lines.count == 3)
            #expect(lines.first == "false")
            #expect(lines.dropFirst().first?.hasPrefix("false\t") == true)
            #expect(output.stdout.contains("'popen' not supported"))
            #expect(output.stdout.contains("dynamic libraries not enabled"))
        }
    }

    // The timeout's ios_kill() runs on the command's SessionThread, where ios_system's session
    // is the command's, so a busy loop ends and the next command runs.
    @Test func luaStopsAtTheTimeout() async throws {
        try await withFolder { folder in
            let looping = try await shell.run(
                ShellRequest(command: "lua -e 'while true do end'", cwd: folder, timeout: 1))
            #expect(looping.code != 0)
            let next = try await run("lua -e 'print(2)'", in: folder)
            #expect(next.stdout == "2\n")
        }
    }

    // MARK: vim and xxd

    @Test func vimSaysItIsModified() async throws {
        try await withFolder { folder in
            let output = try await run("vim --version", in: folder)
            #expect(output.code == 0)
            let lines = output.stdout.split(separator: "\n").prefix(6).map(String.init)
            #expect(lines.first?.hasPrefix("VIM - Vi IMproved 9.2") == true)
            #expect(lines.contains("Included patches: 1-1523"))
            #expect(lines.contains("Modified by Duskcode (iOS port)"))
        }
    }

    @Test func vimEditsAFileAgainAndAgain() async throws {
        try await withFolder { folder in
            let file = folder.appending(path: "notes.txt")
            try "hello world\n".write(to: file, atomically: true, encoding: .utf8)
            for word in ["vim", "again"] {
                let output = try await run("vim -Nes -c '%s/\\w\\+$/\(word)/' -c wq notes.txt", in: folder)
                #expect(output.code == 0, "\(output.text)")
                #expect(try String(contentsOf: file, encoding: .utf8) == "hello \(word)\n")
            }
        }
    }

    @Test func vimFindsItsRuntimeAndTerminfo() async throws {
        try await withFolder { folder in
            let probe = """
                redir! > probe.txt
                filetype on
                syntax on
                echo exists('g:syntax_on') exists('did_load_filetypes') &t_Co &term
                redir END
                qa!
                """
            try probe.write(to: folder.appending(path: "probe.vim"), atomically: true, encoding: .utf8)
            let output = try await run("vim -N -u NONE -T xterm-256color -S probe.vim", in: folder)
            #expect(output.code == 0, "\(output.text)")
            let result = try String(contentsOf: folder.appending(path: "probe.txt"), encoding: .utf8)
            #expect(result.trimmingCharacters(in: .whitespacesAndNewlines) == "1 1 256 xterm-256color")
        }
    }

    @Test func vimNeverStartsAProgram() async throws {
        try await withFolder { folder in
            let marker = folder.appending(path: "marker").path(percentEncoded: false)
            let output = try await run(
                "vim -Nes -c 'call system(\"touch \(marker)\")' -c '!touch \(marker)' -c 'qa!'", in: folder)
            #expect(output.code != 0)
            #expect(!FileManager.default.fileExists(atPath: marker), "vim ran a local program")
        }
    }

    /// At the terminal vim has a tty: no "not a terminal" warnings (and no 2 s wait after
    /// them), and no E1286 from a regexp timeout that iOS cannot arm. `:q` ends it.
    @Test func vimStartsAtTheTerminalWithoutWarnings() async throws {
        try await withFolder { folder in
            try "hello\n".write(to: folder.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
            let input = ShellInput()
            let printed = Printed()
            input.send(Array("/hel\r:q\r".utf8))
            let output = try await shell.run(ShellRequest(command: "vim notes.txt", cwd: folder, timeout: 20, input: input)) {
                printed.add($0)
            }
            #expect(output.code == 0, "\(printed.text)")
            for warning in ["not to a terminal", "not from a terminal", "E1286"] {
                #expect(!printed.text.contains(warning), "\(warning)")
            }
        }
    }

    private final class Printed: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ event: ShellEvent) { if case let .output(chunk) = event { lock.withLock { data.append(chunk) } } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    @Test func xxdRoundTripsThroughAPipe() async throws {
        try await withFolder { folder in
            try "hello\n".write(to: folder.appending(path: "a"), atomically: true, encoding: .utf8)
            let dump = try await run("xxd -p a", in: folder)
            #expect(dump.stdout == "68656c6c6f0a\n")
            let back = try await run("xxd a | xxd -r", in: folder)
            #expect(back.code == 0, "\(back.text)")
            #expect(back.stdout == "hello\n")
        }
    }

    // MARK: Helpers

    private func run(_ command: String, in folder: URL) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 30))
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
