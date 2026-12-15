import Testing
@testable import DuskCore

@Suite struct MarkdownTests {
    let parser = DuskMarkdownParser()

    @Test func strongInlineAndUnclosedStreamingCode() {
        let b = parser.parse("Адрес: **192.0.2.1** (через `curl`).\n\n```bash\nprintf '**raw**'")
        #expect(b[0].runs[1].text == "192.0.2.1")
        #expect(b[0].runs[1].bold && b[0].runs[3].code)
        #expect(b[1].kind == "code")
        #expect(b[1].language == "bash")
        #expect(b[1].runs[0].text == "printf '**raw**'")
        #expect(!b[1].runs[0].bold)
        #expect(parser.parse("**partial")[0].runs[0].text == "**partial")
    }

    @Test func nestedListsTablesAndLinks() {
        let b = parser.parse("> ## **Title**\n\n3. one\n   - [x] ~~done~~\n4. next\n\n|Name|Value|\n|---|---|\n|*x*|**42**|")
        #expect(b[0].quote && b[0].level == 2)
        #expect(b[1].marker == "3.")
        #expect(b[2].indent == 1 && b[2].marker == "☑" && b[2].runs[0].strike)
        #expect(b[3].marker == "4.")
        #expect(b[4].kind == "table")
        #expect(b[4].rows[1][0][0].italic && b[4].rows[1][1][0].bold)
        let links = parser.parse("[web](https://example.test) [local](file:///etc) [bad](javascript:alert) ![alt](https://image.test)")
        #expect(links[0].runs.filter { $0.link != nil }.count == 1)
        #expect(links[0].runs.first { $0.link != nil }?.link == "https://example.test/")
    }

    @Test func emptyAndRuleAndBullets() {
        #expect(parser.parse("").isEmpty)
        let b = parser.parse("- a\n- b\n\n---\n\n- [ ] todo")
        #expect(b[0].marker == "•" && b[0].runs[0].text == "a")
        #expect(b[1].marker == "•")
        #expect(b[2].kind == "rule")
        #expect(b[3].marker == "☐")
    }

    @Test func linksRejectCredentialsAndHostless() {
        let b = parser.parse("[a](https://user:pw@example.test) [b](http:///x) [c](http://ok.test/p?q=1)")
        #expect(b[0].runs.compactMap(\.link) == ["http://ok.test/p?q=1"])
    }

    @Test func htmlIsTextAndImagesKeepAlt() {
        let b = parser.parse("<b>hi</b>\n\n![alt text](https://x.test/i.png)")
        #expect(b[0].runs.map(\.text).joined().contains("<b>"))
        #expect(b[1].runs.map(\.text).joined() == "alt text")
    }

    @Test func codeBlockLanguageTruncatedAndIndent() {
        let long = String(repeating: "x", count: 50)
        let b = parser.parse("```\(long) extra\ncode\n```\n\n    indented")
        #expect(b[0].language.count == 32)
        #expect(b[0].runs[0].text == "code\n")
        #expect(b[1].kind == "code" && b[1].language == "")
    }

    @Test func softBreakAndDeepIndentCap() {
        #expect(parser.parse("a\nb")[0].runs[0].text == "a\nb")
        var s = ""
        for i in 0..<9 { s += String(repeating: "  ", count: i) + "- x\(i)\n" }
        #expect(parser.parse(s).map(\.indent).max() == 6)
    }

    @Test func partialStreamingNeverCrashes() {
        let text = "# T\n\n| a | b |\n|---|---|\n| 1 | **2** |\n\n- [x] ~~d~~ `c` [l](https://e.test)\n\n```swift\nlet x = 1\n```"
        for end in text.indices { _ = parser.parse(String(text[..<end])) }
    }
}

@Test func aLoneHTTPSImageBecomesAnImageBlock() {
    let parser = DuskMarkdownParser()
    let blocks = parser.parse("Look:\n\n![A red fox](https://upload.wikimedia.org/fox.jpg)\n\nText ![inline](https://e.example/i.png) here")
    #expect(blocks.map(\.kind) == ["text", "image", "text"])
    #expect(blocks[1].runs == [MarkdownRun(text: "A red fox", link: "https://upload.wikimedia.org/fox.jpg")])
    #expect(blocks[2].runs.map(\.text).joined() == "Text inline here")
    #expect(parser.parse("![x](http://e.example/i.png)").map(\.kind) == ["text"])
    #expect(parser.parse("![x](javascript:alert(1))").map(\.kind) == ["text"])
}
