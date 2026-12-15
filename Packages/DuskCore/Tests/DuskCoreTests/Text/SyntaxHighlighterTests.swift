import Testing
@testable import DuskCore

/// Deterministic generator so failures reproduce.
private struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func pick<T>(_ items: [T]) -> T { items[Int(next() % UInt64(items.count))] }
}

private let pieces: [String] = [
    "\"", "'", "`", "/*", "*/", "//", "#", "\\", "0", "42", "3.5e-2", "0x1F", "1_000",
    "let", "def", "if", "fi", "true", "null", "SELECT", "func", "Foo", "foo", "$", "${", "$HOME",
    "(", ")", "{", "}", "=", ":", "::", "-", "--", "+", "@@ ", "--- ", "+++ ", "diff --git ", "\"\"\"",
    " ", "  ", "\t", "\n", "\r\n", "\r", "\u{0}", "😀", "e\u{301}", "é", "a", "-x",
]

private func tokens(_ code: String, _ language: String) -> [String] {
    SyntaxHighlighter.segments(code, language: language)
        .filter { $0.token != .plain }
        .map { "\($0.token.rawValue):\($0.text)" }
}

@Suite struct SyntaxHighlighterTests {
    @Test func roundTripsRandomInputsForEveryLanguage() {
        var rng = SplitMix64(state: 0xD05C)
        for language in SyntaxLanguages.ids + ["unknown", ""] {
            for _ in 0..<300 {
                let count = Int(rng.next() % 40)
                let input = (0..<count).map { _ in rng.pick(pieces) }.joined()
                let segments = SyntaxHighlighter.segments(input, language: language)
                let joined = segments.map(\.text).joined()
                #expect(Array(joined.utf8) == Array(input.utf8), "\(language): \(input.debugDescription)")
                #expect(segments.allSatisfy { !$0.text.isEmpty })
                #expect(zip(segments, segments.dropFirst()).allSatisfy { $0.token != $1.token })
            }
        }
    }

    @Test func swiftKeywordOperatorStringComment() {
        #expect(tokens("let x = \"a\" // c", "swift") == [
            "keyword:let", "operator:=", "string:\"a\"", "comment:// c",
        ])
    }

    @Test func pythonDefAndTripleQuotes() {
        #expect(tokens("def f():", "python") == ["keyword:def", "function:f", "operator::"])
        #expect(tokens("x = \"\"\"a\nb\"\"\" # c", "py") == [
            "operator:=", "string:\"\"\"a\nb\"\"\"", "comment:# c",
        ])
    }

    @Test func rustLifetimesMacrosAndTypes() {
        #expect(tokens("fn f<'a>(x: &'a str) { println!(\"{}\", 1) }", "rust") == [
            "keyword:fn", "operator:<", "type:'a", "operator:>", "operator::",
            "operator:&", "type:'a", "type:str", "function:println", "operator:!", "string:\"{}\"", "number:1",
        ])
    }

    @Test func diffLines() {
        let code = "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new\n ctx\n"
        #expect(SyntaxHighlighter.segments(code, language: "diff") == [
            SyntaxSegment(text: "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n", token: .hunk),
            SyntaxSegment(text: "-old\n", token: .removed),
            SyntaxSegment(text: "+new\n", token: .added),
            SyntaxSegment(text: " ctx\n", token: .plain),
        ])
    }

    @Test func jsonKeysValuesAndLiterals() {
        #expect(tokens("{\"a\": true, \"b\": null, \"n\": -1.5e3}", "json") == [
            "string:\"a\"", "keyword:true", "string:\"b\"", "keyword:null", "string:\"n\"", "number:-1.5e3",
        ])
    }

    @Test func yamlKeysCommentsAndLiterals() {
        #expect(tokens("name: x # c\nok: Yes\nurl: http://a", "yml") == [
            "function:name", "comment:# c", "function:ok", "keyword:Yes", "function:url",
        ])
    }

    @Test func shellKeywordsVariablesAndComments() {
        #expect(tokens("if [ -n \"$X\" ]; then echo $HOME ${A}; fi # done", "bash") == [
            "keyword:if", "string:\"$X\"", "keyword:then", "type:$HOME", "type:${A}", "keyword:fi", "comment:# done",
        ])
        #expect(tokens("echo a#b $#", "sh") == ["type:$#"])
    }

    @Test func sqlIsCaseInsensitive() {
        #expect(tokens("Select count(*) FROM t -- n", "sql") == [
            "keyword:Select", "function:count", "operator:*", "keyword:FROM", "comment:-- n",
        ])
    }

    @Test func preprocessorAndBlockComments() {
        #expect(tokens("#include <a.h>\nint main() /* c */", "c") == [
            "keyword:#include", "operator:<", "operator:>", "keyword:int", "function:main", "comment:/* c */",
        ])
    }

    @Test func unterminatedStringsAndComments() {
        #expect(tokens("\"abc", "swift") == ["string:\"abc"])
        #expect(tokens("x = 'a\ny", "python") == ["operator:=", "string:'a"])
        #expect(tokens("a /* open\n\nstill", "c") == ["comment:/* open\n\nstill"])
        #expect(tokens("\"a\\", "swift") == ["string:\"a\\"])
        #expect(tokens("\"\"\"open\nstill", "python") == ["string:\"\"\"open\nstill"])
    }

    @Test func genericLexerForUnknownLanguages() {
        #expect(tokens("x = 'a' # c 3\ny 42 // z", "nope") == [
            "string:'a'", "comment:# c 3", "number:42", "comment:// z",
        ])
        #expect(tokens("it's http://a.b", "") == [])
    }

    @Test func emptyInputHasNoSegments() {
        #expect(SyntaxHighlighter.segments("", language: "swift").isEmpty)
    }

    @Test func hostileShapesStayLinearAndLossless() {
        let shapes = [
            String(repeating: "\"", count: 30_000),
            String(repeating: "/*", count: 15_000),
            String(repeating: "${", count: 10_000),
            String(repeating: "a b ", count: 8_000),
            String(repeating: "1e+", count: 8_000),
            String(repeating: "x" + String(repeating: " ", count: 20), count: 800) + "(",
            "\r\n" + String(repeating: "e\u{301}😀\u{0}", count: 6_000),
        ]
        for shape in shapes {
            for language in ["swift", "shell", "yaml", "diff", "x"] {
                let joined = SyntaxHighlighter.segments(shape, language: language).map(\.text).joined()
                #expect(Array(joined.utf8) == Array(shape.utf8))
            }
        }
    }

    @Test func capKeepsTheTailPlain() {
        let tail = "\"str\" // c"
        let code = String(repeating: "a", count: 70_000) + tail
        let segments = SyntaxHighlighter.segments(code, language: "swift")
        #expect(segments.map(\.text).joined() == code)
        #expect(segments.last?.token == .plain)
        #expect(segments.last?.text.hasSuffix(tail) == true)
        #expect(segments.count == 1)
    }

    @Test func capDoesNotSplitACharacter() {
        let code = String(repeating: "a", count: SyntaxHighlighter.maxInput - 1) + "e\u{301}😀\r\n\"x\""
        let segments = SyntaxHighlighter.segments(code, language: "swift")
        #expect(Array(segments.map(\.text).joined().utf8) == Array(code.utf8))
        #expect(segments.last?.token == .plain)
    }

    @Test func fenceNamesResolveToCanonicalIds() {
        #expect(SyntaxHighlighter.language("Swift") == "swift")
        #expect(SyntaxHighlighter.language("tsx") == "typescript")
        #expect(SyntaxHighlighter.language("c++") == "cpp")
        #expect(SyntaxHighlighter.language("bash") == "shell")
        #expect(SyntaxHighlighter.language("C#") == "csharp")
        #expect(SyntaxHighlighter.language("patch") == "diff")
        #expect(SyntaxHighlighter.language("{.python title=x}") == "python")
        #expect(SyntaxHighlighter.language("language-rs") == "rust")
        #expect(SyntaxHighlighter.language("nope") == nil)
        #expect(SyntaxHighlighter.language("") == nil)
        #expect(SyntaxHighlighter.language("  ") == nil)
    }

    @Test func everyCanonicalIdResolvesToItself() {
        for id in SyntaxLanguages.ids { #expect(SyntaxHighlighter.language(id) == id) }
        #expect(SyntaxLanguages.ids.count == 17)
    }
}
