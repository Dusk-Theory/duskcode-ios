import Foundation
import Testing
@testable import DuskShell

@Suite struct ProjectInventoryCapture {
    @Test func isNilWithoutAFolder() throws {
        let folder = try TemporaryFolder()
        try folder.write("file", "x")
        #expect(ProjectInventory.capture(folder.url.appending(path: "missing")) == nil)
        #expect(ProjectInventory.capture(folder.url.appending(path: "file")) == nil)
    }

    @Test func readsTextFilesByRelativePath() throws {
        let folder = try TemporaryFolder()
        try folder.write("a.txt", "one")
        try folder.write("src/b.swift", "two")
        try folder.write("src/deep/c", "")
        let inventory = try #require(ProjectInventory.capture(folder.url))
        #expect(inventory == ProjectInventory(text: ["a.txt": "one", "src/b.swift": "two", "src/deep/c": ""]))
    }

    @Test func neverLooksAtHiddenBuildOrSecretNames() throws {
        let folder = try TemporaryFolder()
        try folder.write("kept", "k")
        for name in [".env", ".git/config", "node_modules/x/index.js", "target/out", "build/x", "dist/x", "__pycache__/m",
                     "vendor/v", "sub/.hidden/f", "id.key", "cert.pem", "a.p12", "k.jks", "x.keystore", "data.db",
                     "Cargo.lock", "app.jar", "app.apk", "lib.so", "A.class", "i.png", "i.jpg", "z.zip", "prod.env",
                     "app/local.properties", "credentials/x", "my/secrets.json", "x.sqlite", "y.sqlite3"] {
            try folder.write(name, "secret")
        }
        let inventory = try #require(ProjectInventory.capture(folder.url))
        #expect(inventory == ProjectInventory(text: ["kept": "k"]))
    }

    @Test func doesNotFollowSymlinks() throws {
        let outside = try TemporaryFolder()
        try outside.write("private", "p")
        let folder = try TemporaryFolder()
        try folder.write("real", "r")
        try folder.link("file-link", to: outside.url.appending(path: "private").path)
        try folder.link("folder-link", to: outside.url.path)
        let inventory = try #require(ProjectInventory.capture(folder.url))
        #expect(inventory == ProjectInventory(text: ["real": "r"]))
    }

    @Test func skipsLargeBinaryAndNonUTF8Files() throws {
        let folder = try TemporaryFolder()
        try folder.write("limit", String(repeating: "a", count: ProjectInventory.sizeLimit))
        try folder.write("large", String(repeating: "a", count: ProjectInventory.sizeLimit + 1))
        try folder.write("binary", "a\0b")
        try Data([0xFF, 0xFE, 0x41]).write(to: folder.url.appending(path: "latin"))
        let inventory = try #require(ProjectInventory.capture(folder.url))
        #expect(Set(inventory.text.keys) == ["limit"])
        #expect(inventory.skipped == ["large", "binary", "latin"])
        #expect(!inventory.partial)
    }

    @Test func stopsReadingAtTheTotalLimit() throws {
        let folder = try TemporaryFolder()
        let size = ProjectInventory.sizeLimit
        for index in 0..<4 { try folder.write("f\(index)", String(repeating: "x", count: size)) }
        let inventory = try #require(ProjectInventory.capture(folder.url))
        #expect(inventory.text.count == ProjectInventory.totalLimit / size)
        #expect(inventory.skipped.count == 4 - inventory.text.count)
        #expect(inventory.text.values.reduce(0) { $0 + $1.utf8.count } <= ProjectInventory.totalLimit)
    }

    @Test func marksTheWalkPartialPastTheFileLimit() throws {
        let folder = try TemporaryFolder()
        for index in 0...ProjectInventory.fileLimit { try folder.write("f\(index)", "x") }
        let inventory = try #require(ProjectInventory.capture(folder.url))
        #expect(inventory.partial)
        #expect(inventory.text.count == ProjectInventory.fileLimit)
    }
}
