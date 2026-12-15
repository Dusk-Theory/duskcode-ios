import Foundation
import Testing
@testable import DuskShell

@Suite struct ValidPath {
    @Test func acceptsRelativePathsOfPlainNames() {
        for path in ["a", "a/b/c", "my project", "...", ".hidden", "a..b", "проект/ü", "café", "cafe\u{301}", "日本/語",
                     " a", "a-b_c.d", String(repeating: "x", count: 300)] {
            #expect(validPath(path), "\(path.debugDescription)")
        }
    }

    @Test func rejectsEmptyDotAndAbsoluteComponents() {
        for path in ["", " ", "\t", "/", "/a", "a/", "a//b", ".", "..", "./a", "a/.", "a/../b", "../a", "a/..",
                     String(repeating: "x", count: 301)] {
            #expect(!validPath(path), "\(path.debugDescription)")
        }
    }

    @Test func rejectsControlCharacters() {
        for path in ["a\0b", "a\nb", "a\rb", "a\tb", "a\u{1B}[31m", "a\u{7F}", "a\u{85}", "a\u{9B}"] {
            #expect(!validPath(path), "\(path.debugDescription)")
        }
    }

    /// Regression: a slash joined to a following combining mark is one Character, so a
    /// Character split read "../\u{301}" as one plain name; the file system reads "..".
    @Test func splitsAtSlashesJoinedToTheNextScalar() throws {
        for path in ["../\u{301}", "../\u{301}x/y", "a/../../\u{FE0F}", "../\u{200D}"] {
            #expect(!validPath(path), "\(path.debugDescription)")
        }
        #expect(validPath("a/\u{301}") && validPath("\u{301}x/y") && validPath("a/..\u{301}"))
        let parent = try TemporaryFolder()
        try parent.make("workspace")
        let workspace = parent.url.appending(path: "workspace", directoryHint: .isDirectory)
        #expect(projectFolder("../\u{301}", in: workspace, create: true) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.url.path) == ["workspace"])
    }

    /// Format characters are not control characters: they pass (see the report on
    /// bidi overrides in names).
    @Test func acceptsFormatCharacters() {
        #expect(validPath("a\u{202E}b") && validPath("a\u{200B}b"))
    }
}

@Suite struct ProjectFolder {
    @Test func theEmptyRootIsTheWorkspaceAndIsCreated() throws {
        let folder = try TemporaryFolder()
        let workspace = folder.url.appending(path: "new/workspace", directoryHint: .isDirectory)
        #expect(projectFolder("", in: workspace) == workspace)
        #expect(FileManager.default.fileExists(atPath: workspace.path))
    }

    @Test func entersExistingAndCreatesMissingFolders() throws {
        let folder = try TemporaryFolder()
        try folder.make("a/b")
        #expect(projectFolder("a/b", in: folder.url)?.path == folder.url.appending(path: "a/b").path)
        #expect(projectFolder("a/c", in: folder.url) == nil)
        #expect(projectFolder("a/c/d", in: folder.url, create: true)?.path == folder.url.appending(path: "a/c/d").path)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.url.appending(path: "a/c/d").path, isDirectory: &isDirectory)
            && isDirectory.boolValue)
    }

    /// Regression: the walk checked "name/" with lstat, which follows a link, so a
    /// symlink in the workspace led anywhere.
    @Test func refusesSymlinks() throws {
        let outside = try TemporaryFolder()
        let folder = try TemporaryFolder()
        try folder.make("a")
        try folder.link("out", to: outside.url.path)
        try folder.link("a/up", to: "..")
        try folder.link("inner", to: "a")
        for root in ["out", "out/x", "a/up", "a/up/a", "inner", "inner/b"] {
            #expect(projectFolder(root, in: folder.url) == nil, "\(root)")
            #expect(projectFolder(root, in: folder.url, create: true) == nil, "\(root)")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.url.path).isEmpty)
    }

    @Test func refusesFilesAndInvalidPaths() throws {
        let folder = try TemporaryFolder()
        try folder.make("a")
        try folder.write("file", "x")
        for root in ["file", "file/x", "..", "/tmp", "a/../a", "a//b"] {
            #expect(projectFolder(root, in: folder.url) == nil, "\(root)")
            #expect(projectFolder(root, in: folder.url, create: true) == nil, "\(root)")
        }
    }

    @Test func findsAFolderUnderEitherNormalisation() throws {
        let folder = try TemporaryFolder()
        try folder.make("caf\u{E9}")
        #expect(projectFolder("cafe\u{301}", in: folder.url) != nil)
    }

    @Test func failsOnNamesTooLongForTheFileSystem() throws {
        let folder = try TemporaryFolder()
        #expect(projectFolder(String(repeating: "x", count: 255), in: folder.url, create: true) != nil)
        #expect(projectFolder(String(repeating: "y", count: 256), in: folder.url, create: true) == nil)
    }
}
