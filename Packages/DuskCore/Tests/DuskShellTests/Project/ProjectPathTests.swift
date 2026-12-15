import Foundation
import Testing
@testable import DuskShell

@Suite struct QuotePath {
    @Test func wrapsInSingleQuotes() {
        #expect(quotePath("a b") == "'a b'")
        #expect(quotePath("") == "''")
        #expect(quotePath("it's") == "'it'\\''s'")
        #expect(quotePath("$HOME;`x`\\\"") == "'$HOME;`x`\\\"'")
    }
}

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

    /// Format characters are not control characters: they pass (see the report on
    /// bidi overrides in names).
    @Test func acceptsFormatCharacters() {
        #expect(validPath("a\u{202E}b") && validPath("a\u{200B}b"))
    }
}

@Suite struct EnterProject {
    @Test func walksOneComponentAtATime() {
        #expect(enterProject("") == "")
        #expect(enterProject("a/b c") == "[ ! -L './a' ] && cd './a' || exit 125\n[ ! -L './b c' ] && cd './b c' || exit 125\n")
        #expect(enterProject("it's", create: true)
            == "[ ! -L './it'\\''s' ] && ([ -d './it'\\''s' ] || mkdir './it'\\''s') && cd './it'\\''s' || exit 125\n")
    }

    @Test func refusesAnInvalidPath() async {
        await #expect(processExitsWith: .failure) { _ = enterProject("../x") }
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
