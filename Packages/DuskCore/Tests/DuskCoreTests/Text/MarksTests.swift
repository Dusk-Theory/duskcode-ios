import Testing
@testable import DuskCore

@Suite struct MarksTests {
    private func labels(_ text: String) -> [String] {
        Marks.spans(text).map { span in
            switch span {
            case let .text(text): "t:" + text
            case let .mark(tone, text): tone.rawValue + ":" + text
            }
        }
    }

    @Test func labelsAreFoundAndTheRestStaysText() {
        #expect(labels("Build {{success: Passed}}, lint {{danger:3 failed}}.")
            == ["t:Build ", "success:Passed", "t:, lint ", "danger:3 failed", "t:."])
        #expect(Marks.unmarked("a {{info: b}} c {{red: d}}") == "a b c {{red: d}}")
        #expect(Marks.spans("").isEmpty)
    }

    @Test func whatIsNotExactlyALabelStaysText() {
        let limit = String(repeating: "x", count: Marks.maxLabel)
        #expect(labels("{{info: \(limit)}}") == ["info:" + limit])
        #expect(labels("{{info: \(limit)x}}") == ["t:{{info: \(limit)x}}"])
        for text in ["{{red: x}}", "{{Success: x}}", "{{success x}}", "{{success:}}", "{{success: }}",
                     "{{success:  x}}", "{{success: x }}", "{{success: x}", "{{success: a\nb}}",
                     "{{success: [a](http://b)}}", "{{success: <b>a</b>}}", "{{success: `a`}}",
                     "{{success: a_b}}", "{{success: a\u{202E}b}}"] {
            #expect(labels(text) == ["t:" + text], "\(text)")
        }
        #expect(labels("{{success: {{info: a}}") == ["t:{{success: ", "info:a"])
    }

    @Test func parserSplitsLabelsOutOfProseButNotCode() {
        let blocks = DuskMarkdownParser().parse("Tests {{success: ok}} and `{{danger: no}}`\n\n> > deep")
        #expect(blocks[0].runs.contains { $0.tone == .success && $0.text == "ok" })
        #expect(blocks[0].runs.contains { $0.code && $0.text == "{{danger: no}}" })
        #expect(blocks[1].quoteDepth == 2 && blocks[1].quote)
        let table = DuskMarkdownParser().parse("|a|b|c|\n|:-|:-:|-:|\n|1|2|3|")
        #expect(table[0].alignments == ["left", "center", "right"])
    }
}
