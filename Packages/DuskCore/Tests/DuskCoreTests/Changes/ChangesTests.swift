import Testing
@testable import DuskCore

@Suite struct ChangesTests {
    let differ = LineDiffer()

    @Test func unifiedChangesCoverEditsMovesAndEmptyFiles() {
        let c = differ.compare(before: ["a": "a\nb\n", "gone": "old"],
                               after: ["a": "a\nc\n", "empty": ""], partial: false)
        #expect(c.files.map(\.path) == ["a", "empty", "gone"])
        let a = c.files[0]
        #expect(a.added == 1 && a.removed == 1)
        #expect(a.patch == "@@ -1,2 +1,2 @@\n a\n-b\n+c\n")
        #expect(a.kind == "modified")
        #expect(c.files[1].kind == "added")
        #expect(c.files[2].kind == "deleted")
        #expect(c.files[2].patch == "@@ -1 +0,0 @@\n-old\n")
        #expect(!c.partial)
    }

    @Test func unchangedFilesAreSkippedAndPartialKept() {
        let c = differ.compare(before: ["x": "1"], after: ["x": "1"], partial: true)
        #expect(c.files.isEmpty && c.partial)
    }

    @Test func addedFileHunk() {
        let c = differ.compare(before: [:], after: ["n": "l1\nl2\n"], partial: false)
        #expect(c.files[0].patch == "@@ -0,0 +1,2 @@\n+l1\n+l2\n")
        #expect(c.files[0].added == 2)
    }

    @Test func contextAndSeparateHunks() {
        let old = (1...30).map { "line\($0)\n" }.joined()
        var lines = (1...30).map { "line\($0)\n" }
        lines[1] = "changed2\n"
        lines[27] = "changed28\n"
        let c = differ.compare(before: ["f": old], after: ["f": lines.joined()], partial: false)
        let patch = c.files[0].patch
        #expect(patch.components(separatedBy: "@@ -").count == 3)
        #expect(patch.hasPrefix("@@ -1,5 +1,5 @@\n line1\n-line2\n+changed2\n line3\n line4\n line5\n"))
        #expect(c.files[0].added == 2 && c.files[0].removed == 2)
    }

    @Test func missingTrailingNewline() {
        let c = differ.compare(before: ["f": "a\nb"], after: ["f": "a\nb\n"], partial: false)
        #expect(c.files[0].added == 1 && c.files[0].removed == 1)
    }

    @Test func limitsFilesAndCharacters() {
        var after: [String: String] = [:]
        for i in 0..<50 { after[String(format: "f%02d", i)] = "x\n" }
        let c = differ.compare(before: [:], after: after, partial: false)
        #expect(c.files.count == 40 && c.partial)

        let big = String(repeating: "abcdefghij\n", count: 3000)
        let d = differ.compare(before: [:], after: ["a": big, "b": big, "c": big], partial: false)
        #expect(d.files[0].patch.unicodeScalars.count == 10000 && d.files[0].truncated)
        #expect(d.files[1].patch.unicodeScalars.count == 10000)
        #expect(d.files[2].patch.unicodeScalars.count == 4000)
        #expect(d.files.count == 3)
        let e = differ.compare(before: [:], after: ["a": big, "b": big, "c": big, "d": "x\n"], partial: false)
        #expect(e.files.count == 3 && e.partial)
    }

    @Test func sortedByBytes() {
        let c = differ.compare(before: [:], after: ["b": "1", "B": "1", "a": "1"], partial: false)
        #expect(c.files.map(\.path) == ["B", "a", "b"])
    }

    @Test func largeUnrelatedFilesStayBounded() {
        let a = (0..<3000).map { "a\($0)\n" }.joined()
        let b = (0..<3000).map { "b\($0)\n" }.joined()
        let c = differ.compare(before: ["f": a], after: ["f": b], partial: false)
        #expect(c.files[0].added == 3000 && c.files[0].removed == 3000)
    }
}
