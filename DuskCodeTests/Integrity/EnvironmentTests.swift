import Foundation
import Testing
@testable import DuskCode

struct EnvironmentTests {
    @Test func guestRuntimeAndPackageRootAreSeparateFromHostIntegrity() {
        let home = "/container"
        let root = home + "/Library/Procursus"
        let paths = [root + "/usr/bin/apt", root + "/usr/bin/dpkg", root + "/var/lib/dpkg/status"]
        #expect(IntegrityCheck.detectContainer(images: [], home: home, exists: paths.contains) == .packageRoot)
        #expect(IntegrityCheck.detectContainer(images: [], home: home, exists: { $0 == paths[0] }) == nil)
        #expect(IntegrityCheck.detectContainer(images: ["/guest/boot/rtpatch"], home: home, exists: { _ in false }) == .nyxian)
        #expect(IntegrityCheck.detectContainer(images: ["/tmp/Nyxian.app/NotNyxian"], home: home, exists: { _ in false }) == nil)
    }

    @Test func packageCompletionReflectsInstallAndRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let bin = root.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tool = bin.appending(path: "my-tool")
        for name in ["my-tool", "invalid;name", ".secret"] {
            try Data().write(to: bin.appending(path: name))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appending(path: name).path)
        }
        #expect(IOSSystemShell.installedCommands(in: [root]) == ["my-tool"])
        try FileManager.default.removeItem(at: tool)
        #expect(IOSSystemShell.installedCommands(in: [root]).isEmpty)
    }
}

extension EnvironmentTests {
    @Test func nativeShellRequiresEnvironmentAndSuccessfulProbe() {
        let stock = GuestRuntime.select(guest: false, modified: false, executable: { _ in true }) { _, _ in
            Issue.record("A stock device should not run a probe")
            return true
        }
        #expect(stock == nil)
        let denied = GuestRuntime.select(guest: true, modified: false, executable: { _ in true }) { _, _ in nil }
        #expect(denied == nil)
        let available: Set<String> = ["/usr/bin/sh", "/bin/sh", "/usr/bin/apt"]
        let guest = GuestRuntime.select(guest: true, modified: false, executable: available.contains) { path, _ in
            path == "/bin/sh"
        }
        #expect(guest?.path == "/bin/sh")
        #expect(guest?.apt == true)
        let rootless = GuestRuntime.select(guest: false, modified: true,
            executable: { $0 == "/var/jb/bin/bash" }) { _, _ in false }
        #expect(rootless?.path == "/var/jb/bin/bash")
        #expect(rootless?.apt == false)
        #expect(rootless?.directories.first == "/var/jb/usr/bin")
    }

    @Test func failedNativeLaunchNeverFallsBackToRunningInputAgain() async throws {
        let shell = GuestShell(runtime: GuestRuntime(path: "/missing-dusk-shell", directories: ["/bin"], apt: false))
        let request = ShellRequest(command: "echo unexpected-rerun", cwd: .temporaryDirectory, timeout: 2)
        let result = try await shell.run(request)
        #expect(result.code == nil)
        #expect(!result.text.contains("unexpected-rerun"))
    }
}
