// ssh, scp and sftp as the model runs them: no terminal, stdin and tty /dev/null. They need an
// SSH server, so they run only when the test run names one (an sshd on the Mac, reached from
// the simulator): TEST_RUNNER_DUSK_SSHD_PORT, TEST_RUNNER_DUSK_SSHD_USER and
// TEST_RUNNER_DUSK_SSHD_DIR, a folder with `client` (a key the server accepts), `other` (one it
// refuses), `locked` (one it accepts, encrypted with the passphrase `SSHServer.passphrase`),
// `host2_ed25519.pub` (not the server's host key) and `remote.txt`;
// TEST_RUNNER_DUSK_SSHD_PLAIN_PORT names a second server on the same keys without SFTP. The
// tests fail logins on purpose: the servers need `PerSourcePenalties no`.
//
// The tests change ~/.ssh/known_hosts (HOME is the app container), the file the clients are
// pinned to, and put it back afterwards.
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized, .enabled(if: SSHServer.configured))
struct SSHCommandTests {
    private let shell = IOSSystemShell()

    /// A new host is trusted on first use: its key is recorded and the command runs, with
    /// one line on stderr. The next run says nothing. scp copies through the same pinning.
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
                for noise in ["/dev/tty", "assword", "assphrase", "Pseudo-terminal"] {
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

    /// The agent's command, without a terminal, unlocks a key with the passphrase the user
    /// types in the app's sheet (here a stand-in): it goes into ssh and nowhere else. The
    /// sheet learns from ssh that the host key was trusted only now, and that the host is
    /// this device; the next connection knows the key.
    @Test func theAgentsCommandUnlocksAKeyWithThePassphraseTheUserTypes() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.answer(SSHServer.passphrase))
        try await withPresenter(presenter) {
            try await server.withKnownHosts(nil) { _ in
                try await withFolder { folder in
                    let key = try server.copyKey("locked", to: folder)
                    let command = "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked"
                    let output = try await run(command, in: folder, requester: .agent(turn: 1))
                    #expect(output.code == 0, "\(output.text)")
                    #expect(output.stdout == "unlocked\n")
                    #expect(!output.text.contains(SSHServer.passphrase))
                    #expect(try await run(command, in: folder, requester: .agent(turn: 1)).code == 0)
                    let shown = presenter.shown
                    try #require(shown.count == 2)
                    let prompt = shown[0]
                    #expect(prompt.requester == .agent(turn: 1))
                    #expect(prompt.program == .ssh)
                    let destination = try #require(prompt.destination)
                    #expect(destination.user == server.user)
                    #expect(destination.host == "127.0.0.1")
                    #expect(destination.port == Int(server.port))
                    #expect(prompt.text.hasPrefix("Enter passphrase for key"), "\(prompt.text)")
                    let fingerprint = try #require(prompt.newHostKey)
                    #expect(fingerprint.hasPrefix("SHA256:"))
                    #expect(prompt.warnings == [.thisDevice, .newHostKey(fingerprint)])
                    #expect(shown[1].newHostKey == nil)
                    #expect(presenter.secrets.allSatisfy { $0.isWiped })
                }
            }
        }
    }

    /// The agent's ssh-keygen cannot ask for a passphrase: `-p -N ""` would strip the key's
    /// protection with the passphrase the user types. Refused without a sheet; the key stays.
    @Test func theAgentsSSHKeygenIsNeverAsked() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.answer(SSHServer.passphrase))
        try await withPresenter(presenter) {
            try await withFolder { folder in
                let key = try server.copyKey("locked", to: folder)
                let before = try Data(contentsOf: URL(filePath: key))
                let output = try await run("ssh-keygen -p -N '' -f \(key)", in: folder, requester: .agent(turn: 1))
                #expect(output.code != 0)
                #expect(output.stderr.contains("ssh-keygen passphrases are entered only in the user's own terminal"),
                        "\(output.stderr)")
                #expect(presenter.shown.isEmpty)
                #expect(try Data(contentsOf: URL(filePath: key)) == before)
            }
        }
    }

    /// The user's own ssh-keygen asks, and the sheet shows the line that asks.
    @Test func theUsersSSHKeygenShowsItsCommand() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.answer(SSHServer.passphrase))
        try await withPresenter(presenter) {
            try await withFolder { folder in
                let key = try server.copyKey("locked", to: folder)
                let command = "ssh-keygen -y -f \(key)"
                let output = try await run(command, in: folder, requester: .user)
                #expect(output.code == 0, "\(output.text)")
                #expect(output.stdout.hasPrefix("ssh-ed25519 "))
                let prompt = try #require(presenter.shown.first)
                #expect(prompt.program == .keygen)
                #expect(prompt.command == command)
                #expect(prompt.destination == nil)
            }
        }
    }

    /// Smoke test of ssh inside one dash line: the agent's ssh asks through the sheet and
    /// pipes on, its ssh-keygen is refused in the same line, and an unattended line is
    /// refused without a question.
    @Test func sshAsksAndIsRefusedInsideADashLine() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.answer(SSHServer.passphrase))
        try await withPresenter(presenter) {
            try await server.withKnownHosts(nil) { _ in
                try await withFolder { folder in
                    let key = try server.copyKey("locked", to: folder)
                    let ssh = "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked"
                    let line = "\(ssh) | tr a-z A-Z && ssh-keygen -p -N '' -f \(key) || echo refused"
                    let agent = try await run(line, in: folder, requester: .agent(turn: 7))
                    #expect(agent.stdout == "UNLOCKED\nrefused\n", "\(agent.text)")
                    #expect(agent.stderr.contains("ssh-keygen passphrases are entered only"), "\(agent.stderr)")
                    #expect(presenter.shown.count == 1)

                    let unattended = try await run("\(ssh) || echo refused", in: folder)
                    #expect(unattended.stdout == "refused\n", "\(unattended.text)")
                    #expect(presenter.shown.count == 1)
                }
            }
        }
    }

    /// Cancel in the sheet ends ssh at once, saying the user declined, and the shell stays
    /// usable. After two declines the turn asks no more for that destination.
    @Test func aCancelledPassphraseEndsSSH() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.cancel)
        try await withPresenter(presenter) {
            try await server.withKnownHosts(nil) { _ in
                try await withFolder { folder in
                    let key = try server.copyKey("locked", to: folder)
                    let started = Date()
                    let command = "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked"
                    let output = try await run(command, in: folder, requester: .agent(turn: 42))
                    #expect(Date().timeIntervalSince(started) < 10)
                    #expect(output.code == 255)
                    #expect(output.stderr.contains("The user declined to answer"), "\(output.stderr)")
                    #expect(presenter.shown.count == 1)
                    #expect(try await run("echo next", in: folder).stdout == "next\n")
                    _ = try await run(command, in: folder, requester: .agent(turn: 42))
                    let flooded = try await run(command, in: folder, requester: .agent(turn: 42))
                    #expect(flooded.code == 255)
                    #expect(flooded.stderr.contains("The user declined to answer"), "\(flooded.stderr)")
                    #expect(presenter.shown.count == 2)
                }
            }
        }
    }

    /// The agent's command has a 1 s limit; the user takes longer to type. The limit waits.
    @Test func theTimeLimitWaitsWhileTheUserTypes() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.answerAfter(SSHServer.passphrase, seconds: 2.5))
        try await withPresenter(presenter) {
            try await server.withKnownHosts(nil) { _ in
                try await withFolder { folder in
                    let key = try server.copyKey("locked", to: folder)
                    let request = ShellRequest(command: "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked",
                                               cwd: folder, timeout: 1, requester: .agent(turn: 1))
                    let output = try await shell.run(request)
                    #expect(output.code == 0, "\(output.text)")
                    #expect(output.stdout == "unlocked\n")
                }
            }
        }
    }

    /// Stop while the sheet is open: the question closes, the run ends, the shell is fine.
    @Test func stoppingAQuestionEndsTheRun() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.silent)
        try await withPresenter(presenter) {
            try await server.withKnownHosts(nil) { _ in
                try await withFolder { folder in
                    let key = try server.copyKey("locked", to: folder)
                    let request = ShellRequest(command: "ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked",
                                               cwd: folder, timeout: 30, requester: .agent(turn: 1))
                    let task = Task { [shell] in try await shell.run(request) }
                    try await presenter.waitUntilShown()
                    task.cancel()
                    await #expect(throws: CancellationError.self) { try await task.value }
                    #expect(presenter.closed.count == 1)
                    #expect(shell.taint.cause == nil)
                    #expect(try await run("echo next", in: folder).stdout == "next\n")
                }
            }
        }
    }

    /// A run nobody watches never asks: BatchMode, so the locked key cannot sign in.
    @Test func anUnattendedRunNeverAsksForThePassphrase() async throws {
        let server = try SSHServer()
        let presenter = FakePromptPresenter(.answer(SSHServer.passphrase))
        try await withPresenter(presenter) {
            try await server.withKnownHosts(nil) { _ in
                try await withFolder { folder in
                    let key = try server.copyKey("locked", to: folder)
                    let output = try await run("ssh -i \(key) -p \(server.port) \(server.user)@127.0.0.1 echo unlocked",
                                               in: folder)
                    #expect(output.code == 255, "\(output.text)")
                    #expect(output.stdout.isEmpty)
                    #expect(!output.stderr.contains("assphrase"), "\(output.stderr)")
                    #expect(presenter.shown.isEmpty)
                }
            }
        }
    }

    // MARK: Helpers

    private func run(_ command: String, in folder: URL, requester: ShellRequester = .unattended) async throws -> ShellOutput {
        try await shell.run(ShellRequest(command: command, cwd: folder, timeout: 30, requester: requester))
    }

    /// Runs `body` with `presenter` answering ssh's questions instead of the app's sheet.
    private func withPresenter(_ presenter: FakePromptPresenter, _ body: () async throws -> Void) async throws {
        let broker = SSHPromptBroker.shared
        let saved = broker.presenter
        broker.presenter = presenter
        defer { broker.presenter = saved }
        try await body()
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = IOSSystemShell.workspace
            .appending(path: ".duskcode-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }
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
