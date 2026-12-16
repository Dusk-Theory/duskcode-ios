import Foundation
import Testing
@testable import DuskCode

struct SSHHomeMigrationTests {
    @Test func movesKeysOnceWithoutReplacingAnything() throws {
        try withFolders { legacy, current, defaults in
            try "key".write(to: legacy.appending(path: "id_ed25519"), atomically: true, encoding: .utf8)
            try "pub".write(to: legacy.appending(path: "id_ed25519.pub"), atomically: true, encoding: .utf8)
            try "old".write(to: legacy.appending(path: "known_hosts"), atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: legacy.appending(path: "id_ed25519").path)
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
            try "new".write(to: current.appending(path: "known_hosts"), atomically: true, encoding: .utf8)

            let moved = SSHHomeMigration.runOnce(from: legacy, to: current, defaults: defaults)
            #expect(Set(moved) == ["id_ed25519", "id_ed25519.pub"])
            #expect(try String(contentsOf: current.appending(path: "id_ed25519"), encoding: .utf8) == "key")
            #expect(try String(contentsOf: current.appending(path: "known_hosts"), encoding: .utf8) == "new", "an existing file is never replaced")
            #expect(try String(contentsOf: legacy.appending(path: "known_hosts"), encoding: .utf8) == "old", "what was not moved stays")
            #expect(try permissions(current) == 0o700)
            #expect(try permissions(current.appending(path: "id_ed25519")) == 0o600)

            // Once only: a file planted in the workspace later does not reach ~/.ssh.
            try "planted".write(to: legacy.appending(path: "config"), atomically: true, encoding: .utf8)
            #expect(SSHHomeMigration.runOnce(from: legacy, to: current, defaults: defaults).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: current.appending(path: "config").path))
        }
    }

    @Test func emptyLegacyFolderIsRemovedAndALinkIsNotFollowed() throws {
        try withFolders { legacy, current, _ in
            try "key".write(to: legacy.appending(path: "id_rsa"), atomically: true, encoding: .utf8)
            #expect(try SSHHomeMigration.move(from: legacy, to: current) == ["id_rsa"])
            #expect(!FileManager.default.fileExists(atPath: legacy.path), "an emptied folder goes")
            #expect(try SSHHomeMigration.move(from: legacy, to: current).isEmpty, "nothing to do twice")

            let link = legacy.deletingLastPathComponent().appending(path: "linked")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: current)
            #expect(try SSHHomeMigration.move(from: link, to: legacy).isEmpty, "a link named .ssh is not a folder to move")
        }
    }

    private func permissions(_ url: URL) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? -1
    }

    private func withFolders(_ body: (URL, URL, UserDefaults) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ssh-migration-\(UUID().uuidString)")
        let legacy = root.appending(path: "workspace/.ssh", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let suite = "ssh-migration-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        try body(legacy, root.appending(path: "home/.ssh", directoryHint: .isDirectory), defaults)
    }
}
