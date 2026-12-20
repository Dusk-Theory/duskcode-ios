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
