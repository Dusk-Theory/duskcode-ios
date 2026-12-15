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
