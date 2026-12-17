// ssh, scp and sftp as the model runs them: no terminal, stdin and tty /dev/null. They need an
// SSH server, so they run only when the test run names one (an sshd on the Mac, reached from
// the simulator): TEST_RUNNER_DUSK_SSHD_PORT, TEST_RUNNER_DUSK_SSHD_USER and
// TEST_RUNNER_DUSK_SSHD_DIR, a folder with `client` (a key the server accepts), `other` (one it
// refuses), `locked` (one it accepts, encrypted with the passphrase `SSHServer.passphrase`),
// `host2_ed25519.pub` (not the server's host key) and `remote.txt`;
// TEST_RUNNER_DUSK_SSHD_PLAIN_PORT names a second server on the same keys without SFTP. The
// tests fail logins on purpose: the servers need `PerSourcePenalties no`.
//
// The tests change ~/.ssh/known_hosts (HOME is the app container) and put it back afterwards.
// A password is the `locked` key's passphrase: the server's accounts are real ones, and a
// passphrase takes the same way through read_passphrase() (SSHPASS, the keyboard, or none).
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized, .enabled(if: SSHServer.configured), .oneShellTestAtATime)
struct SSHCommandTests {
    private let shell = IOSSystemShell()

    /// A new host is trusted on first use: its key is recorded and the command runs, with
    /// one line on stderr. The next run says nothing. scp copies the same way.
    @Test func aCommandRunsOnANewHostAndTheKeyIsRecorded() async throws {
        let server = try SSHServer()
        try await server.withKnownHosts(nil) { known in
            try await withFolder { folder in
                let key = try server.copyKey("client", to: folder)
                let first = try await run("ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo remote-ok", in: folder)
                #expect(first.code == 0, "\(first.text)")
                #expect(first.stdout == "remote-ok\n")
                #expect(first.stderr.split(separator: "\n").count == 1, "\(first.stderr)")
                #expect(try String(contentsOf: known, encoding: .utf8).contains("[127.0.0.1]:\(server.port)"))

                let again = try await run("ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo again", in: folder)
                #expect(again.stdout == "again\n")
                #expect(again.stderr.isEmpty, "\(again.stderr)")

                let copy = try await run("scp -i \(key) -P \(server.port) \(server.user)@127.0.0.1:\(server.dir)/remote.txt here.txt",
                                         in: folder)
                #expect(copy.code == 0, "\(copy.text)")
                #expect(try String(contentsOf: folder.appending(path: "here.txt"), encoding: .utf8) == "remote\n")
            }
        }
    }

    /// A host whose key changed since it was recorded is refused, with OpenSSH's warning.
    @Test func aChangedHostKeyIsRefused() async throws {
        let server = try SSHServer()
        let other = try String(contentsOfFile: "\(server.dir)/host2_ed25519.pub", encoding: .utf8)
        let recorded = "[127.0.0.1]:\(server.port) " + other.split(separator: " ").prefix(2).joined(separator: " ") + "\n"
        try await server.withKnownHosts(recorded) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("client", to: folder)
                let refused = try await run("ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo remote-ok", in: folder)
                #expect(refused.code == 255)
                #expect(refused.stdout.isEmpty)
                #expect(refused.stderr.contains("REMOTE HOST IDENTIFICATION HAS CHANGED"), "\(refused.stderr)")
                #expect(refused.stderr.contains("Host key verification failed"), "\(refused.stderr)")
            }
        }
    }

    /// Without a terminal nothing is asked: a key the server refuses fails at once with one
    /// clear line, no prompt and no noise about the missing tty.
    @Test func withoutATerminalAFailedLoginEndsAtOnce() async throws {
        let server = try SSHServer()
        try await server.withKnownHosts(nil) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("other", to: folder)
                let started = Date()
                let denied = try await run("ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo remote-ok", in: folder)
                #expect(Date().timeIntervalSince(started) < 10)
                #expect(denied.code == 255)
                #expect(denied.stderr.contains("Permission denied"), "\(denied.stderr)")
                for noise in ["/dev/tty", "Pseudo-terminal"] {
                    #expect(!denied.stderr.contains(noise), "\(noise): \(denied.stderr)")
                }
                #expect(denied.stderr.split(separator: "\n").count <= 2, "\(denied.stderr)")
            }
        }
    }

    /// A server without SFTP: scp, sftp and `ssh -s sftp` fail with OpenSSH's error (a
    /// fatal() in ssh) and end, and the shell stays usable: ssh's run closes its connection
    /// and its copies of the pipes as a process would.
    @Test func scpAndSftpEndWhenTheServerHasNoSFTP() async throws {
        let server = try SSHServer()
        let port = try #require(server.plainPort)
        try await server.withKnownHosts(nil) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("client", to: folder)
                for command in ["scp -i \(key) -P \(port) \(server.user)@127.0.0.1:\(server.dir)/remote.txt here.txt",
                                "sftp -i \(key) -P \(port) \(server.user)@127.0.0.1",
                                "ssh -i \(key) -p \(port) -s \(server.user)@127.0.0.1 sftp"] {
                    let started = Date()
                    let failed = try await run(command, in: folder)
                    #expect(Date().timeIntervalSince(started) < 10, "\(command)")
                    #expect(failed.code != 0 && failed.code != nil, "\(command): \(failed.text)")
                    #expect(failed.stderr.contains("subsystem request failed"), "\(command): \(failed.text)")
                }
                #expect(try await run("echo next", in: folder).stdout == "next\n")
            }
        }
    }

    /// The model passes the password the user gave it: `sshpass -p`, `sshpass -f`, `sshpass -e`
    /// and `SSHPASS=` before the command all reach ssh, inside a dash line too.
    @Test func sshpassAndSSHPASSAnswerThePassphrase() async throws {
        let server = try SSHServer()
        try await server.withKnownHosts(nil) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("locked", to: folder)
                let ssh = "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked"
                try "\(SSHServer.passphrase)\n".write(to: folder.appending(path: "pass"), atomically: true, encoding: .utf8)
                for line in ["sshpass -p '\(SSHServer.passphrase)' \(ssh)", "SSHPASS='\(SSHServer.passphrase)' \(ssh)",
                             "sshpass -f pass \(ssh)", "export SSHPASS='\(SSHServer.passphrase)'; sshpass -e \(ssh)"] {
                    let output = try await run(line, in: folder)
                    #expect(output.code == 0, "\(line): \(output.text)")
                    #expect(output.stdout == "unlocked\n", "\(line)")
                    #expect(!output.stderr.contains("assphrase"), "\(line): \(output.stderr)")
                }
                let piped = try await run("sshpass -p '\(SSHServer.passphrase)' \(ssh) | tr a-z A-Z", in: folder)
                #expect(piped.stdout == "UNLOCKED\n", "\(piped.text)")
                let copy = try await run("sshpass -p '\(SSHServer.passphrase)' scp -i \(key) -P \(server.port) "
                                         + "\(server.user)@127.0.0.1:\(server.dir)/remote.txt here.txt", in: folder)
                #expect(copy.code == 0, "\(copy.text)")
                let wrong = try await run("sshpass -p wrong \(ssh)", in: folder)
                #expect(wrong.code == 255)
            }
        }
    }

    /// No SSHPASS and no keyboard: the run ends at once and says how to pass the answer,
    /// instead of trying an empty passphrase or waiting for the time limit.
    @Test func withoutSSHPASSTheRunSaysHowToPassIt() async throws {
        let server = try SSHServer()
        try await server.withKnownHosts(nil) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("locked", to: folder)
                let started = Date()
                let output = try await run("ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked", in: folder)
                #expect(Date().timeIntervalSince(started) < 10)
                #expect(output.code == 255, "\(output.text)")
                #expect(output.stderr.contains("Set SSHPASS or use sshpass -p"), "\(output.stderr)")
                #expect(try await run("echo next", in: folder).stdout == "next\n")
            }
        }
    }

    /// At the terminal ssh reads the passphrase from the keyboard (the session's tty).
    @Test func aTypedLineReadsThePassphraseFromTheKeyboard() async throws {
        let server = try SSHServer()
        try await server.withKnownHosts(nil) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("locked", to: folder)
                let input = ShellInput()
                input.send(Array("\(SSHServer.passphrase)\r".utf8), toTTY: true)
                let request = ShellRequest(command: "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked",
                                           cwd: folder, timeout: 30, input: input)
                let screen = Screen()
                let output = try await shell.run(request) { event in
                    if case .output(let data) = event { screen.append(data) }
                }
                #expect(output.code == 0, "\(screen.text)")
                #expect(screen.text.contains("unlocked"), "\(screen.text)")
                #expect(!screen.text.contains(SSHServer.passphrase))
            }
        }
    }

    /// Stop while ssh waits for the keyboard: the run ends and the shell is fine.
    @Test func stoppingAWaitingQuestionEndsTheRun() async throws {
        let server = try SSHServer()
        try await server.withKnownHosts(nil) { _ in
            try await withFolder { folder in
                let key = try server.copyKey("locked", to: folder)
                let request = ShellRequest(command: "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked",
                                           cwd: folder, timeout: 30, input: ShellInput())
                let task = Task { [shell] in try await shell.run(request) { _ in } }
                try await Task.sleep(for: .seconds(2))
                task.cancel()
                await #expect(throws: CancellationError.self) { try await task.value }
                #expect(shell.taint.cause == nil)
                #expect(try await run("echo next", in: folder).stdout == "next\n")
            }
        }
    }

    /// The command line overrides the app's defaults: `-o StrictHostKeyChecking=no` connects
    /// to a host whose key changed (key login only, as OpenSSH allows) and to a new host
    /// without recording it.
    @Test func strictHostKeyCheckingNoIsTheUsersChoice() async throws {
        let server = try SSHServer()
        let other = try String(contentsOfFile: "\(server.dir)/host2_ed25519.pub", encoding: .utf8)
        let recorded = "[127.0.0.1]:\(server.port) " + other.split(separator: " ").prefix(2).joined(separator: " ") + "\n"
        try await server.withKnownHosts(recorded) { known in
            try await withFolder { folder in
                let key = try server.copyKey("client", to: folder)
                let changed = try await run("ssh -o StrictHostKeyChecking=no -i \(key) -p \(server.port) "
                                            + "\(server.user)@127.0.0.1 echo remote-ok", in: folder)
                #expect(changed.code == 0, "\(changed.text)")
                #expect(changed.stdout == "remote-ok\n")
                try FileManager.default.removeItem(at: known)
                let fresh = try await run("ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i \(key) "
                                          + "-p \(server.port) \(server.user)@127.0.0.1 echo remote-ok", in: folder)
                #expect(fresh.code == 0, "\(fresh.text)")
                #expect(!FileManager.default.fileExists(atPath: known.path(percentEncoded: false)))
            }
        }
    }

    // MARK: Helpers

    private func run(_ command: String, in folder: URL) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 30))
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
}

/// What a typed line shows on the terminal (its result keeps no copy of the output).
private final class Screen: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }

    func append(_ more: Data) { lock.withLock { data.append(more) } }
}

/// The SSH server a test run names in its environment.
struct SSHServer {
    /// The passphrase of the `locked` key.
    static let passphrase = "duskcode-test-passphrase"

    static var configured: Bool { ProcessInfo.processInfo.environment["DUSK_SSHD_PORT"] != nil }

    let port: String
    let user: String
    let dir: String
    let plainPort: String?

    init() throws {
        let environment = ProcessInfo.processInfo.environment
        port = try #require(environment["DUSK_SSHD_PORT"])
        user = try #require(environment["DUSK_SSHD_USER"])
        dir = try #require(environment["DUSK_SSHD_DIR"])
        plainPort = environment["DUSK_SSHD_PLAIN_PORT"]
    }

    /// The private key `name` copied into `folder` with mode 0600 (ssh refuses a readable
    /// one); its path.
    func copyKey(_ name: String, to folder: URL) throws -> String {
        let copy = folder.appending(path: name)
        try FileManager.default.copyItem(at: URL(filePath: "\(dir)/\(name)"), to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path(percentEncoded: false))
        return copy.path(percentEncoded: false)
    }

    /// Runs `body` with ~/.ssh/known_hosts holding `text` only (missing for nil),
    /// and puts the user's file back afterwards.
    func withKnownHosts(_ text: String?, _ body: (URL) async throws -> Void) async throws {
        let folder = SSHHomeMigration.current
        let known = folder.appending(path: "known_hosts")
        let saved = try? Data(contentsOf: known)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? manager.removeItem(at: known)
        if let text { try text.write(to: known, atomically: true, encoding: .utf8) }
        defer {
            try? manager.removeItem(at: known)
            if let saved { try? saved.write(to: known) }
        }
        try await body(known)
    }
}
