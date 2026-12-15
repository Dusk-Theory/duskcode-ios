// Project paths as the file system and sh see them: split at every "/" scalar.
import Foundation
import Testing
@testable import DuskCore

@Test func projectPathsAreSplitAtEverySlashScalar() throws {
    let store = try SQLiteStore(path: ":memory:")
    func valid(_ path: String) -> Bool {
        SQLiteStore.validProject(Project(id: 0, name: "n", path: path, termux: false, note: ""))
    }
    // A combining mark joins the slash before it into one Character, but sh and the file
    // system still see "..", "" and ".".
    for path in ["../\u{301}", "a//\u{301}", "a/./\u{301}", "a/../\u{301}b", "./\u{301}"] {
        #expect(!valid(path), "\(path.unicodeScalars.map { String($0.value, radix: 16) })")
    }
    // Format characters: bidi overrides and zero-width characters hide what a path is.
    for path in ["a\u{202E}b", "a\u{200B}b", "a\u{2066}b", "\u{FEFF}a", "a/\u{200D}"] {
        #expect(!valid(path))
    }
    #expect(valid("caf\u{65}\u{301}/ok") && valid("a/.\u{301}") && valid("проект/src"))
    // The limit is in UTF-8 bytes: 256 two-byte letters are 512 bytes, one more is too many.
    #expect(valid(String(repeating: "я", count: 256)))
    #expect(!valid(String(repeating: "я", count: 257)))
    #expect(throws: DuskError.invalidProject) {
        try store.saveProject(chat: 1, project: Project(id: 0, name: "n", path: "../\u{301}", termux: false, note: ""))
    }
}
