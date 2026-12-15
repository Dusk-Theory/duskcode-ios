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

    /// Regression: Foundation's replace compares Characters, so a quote joined to the next
    /// scalar stayed unescaped and ended the quoting early in sh.
    @Test func escapesAQuoteJoinedToTheNextScalar() {
        for (text, inner) in [("a'\u{301}; x", "a'\\''\u{301}; x"), ("'\u{FE0F}", "'\\''\u{FE0F}"),
                              ("\u{600}'", "\u{600}'\\''"), ("'\u{200D}'", "'\\''\u{200D}'\\''")] {
            #expect(Array(quotePath(text).unicodeScalars) == Array(("'" + inner + "'").unicodeScalars), "\(text.debugDescription)")
        }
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
        #expect(enterProject("a/\u{301}b") == "[ ! -L './a' ] && cd './a' || exit 125\n[ ! -L './\u{301}b' ] && cd './\u{301}b' || exit 125\n")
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

/// The a-Shell side, run by the system sh.
@Suite struct EnterProjectInSh {
    /// Run `script` with /bin/sh in `folder`. The script goes in on stdin, as bytes: as an
    /// argument Foundation would convert it to a file system representation first.
    private func sh(_ script: String, in folder: URL) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-s"]
        process.currentDirectoryURL = folder
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// What sh reads back from `quotePath(x)` is x, for strings without NUL (sh stops a
    /// word there). 3 seeds × 60 cases: each case starts a process.
    @Test func quotePathRoundTripsThroughSh() throws {
        let folder = try TemporaryFolder()
        for seed in Property.seeds {
            var rng = SplitMix64(seed: seed)
            for index in 0..<60 {
                let text = String(String.UnicodeScalarView(rng.string().unicodeScalars.filter { $0 != "\0" }))
                let result = try sh("printf '%s' " + quotePath(text), in: folder.url)
                #expect(result.status == 0 && result.output == text, "seed \(seed) case \(index): \(text.debugDescription)")
            }
        }
    }
}

/// Properties of the path rules over generated paths.
@Suite struct ProjectPathProperties {
    private static let components = ["a", "b", "..", ".", "", " ", "out", "up", "file", "new", "é", "e\u{301}",
                                     "\u{202E}x", "x\0", "\n", "..\u{301}", ".\u{200B}.", "~", "$HOME", "'", "\\",
                                     "\u{301}", "\u{301}x", "\u{FE0F}"]

    private static func path(_ rng: inout SplitMix64) -> String {
        let parts = (0..<rng.int(1...5)).map { _ in rng.pick(components) }
        return (rng.int(0...9) == 0 ? "/" : "") + parts.joined(separator: "/")
    }

    /// No accepted path leaves the root lexically: it names no parent and is not absolute.
    @Test func validPathNeverLeavesTheRootLexically() {
        let root = URL(filePath: "/workspace/project", directoryHint: .isDirectory)
        Property.check { rng, seed, index in
            let path = rng.int(0...1) == 0 ? Self.path(&rng) : rng.string()
            guard validPath(path) else { return }
            let resolved = root.appending(path: path).standardizedFileURL.path
            #expect(resolved.unicodeScalars.starts(with: (root.path + "/").unicodeScalars) && path.unicodeScalars.first != "/",
                    "seed \(seed) case \(index): \(path.debugDescription)")
        }
    }
}
