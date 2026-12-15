// HTTP framing, HTML to Markdown and paging: the parts of web_fetch that read what a
// server sent, with their caps.
import Foundation
import Testing
@testable import DuskCore

@Test func chunkedBodiesDecodeAcrossAnySplit() throws {
    let wire = Array("4;ext=1\r\nWiki\r\n5\r\npedia\r\nE\r\n in\r\n\r\nchunks.\r\n0\r\nTrailer: x\r\n\r\n".utf8)
    for split in [1, 3, 7, wire.count] {
        var reader = try BodyReader(framing: .chunked, max: 100)
        var index = 0
        while index < wire.count {
            try reader.feed(Data(wire[index..<min(index + split, wire.count)]))
            index += split
        }
        #expect(reader.complete)
        #expect(String(decoding: try reader.finish(), as: UTF8.self) == "Wikipedia in\r\n\r\nchunks.")
    }
}

@Test func bodiesStopAtTheirCap() throws {
    var chunked = try BodyReader(framing: .chunked, max: 8)
    #expect(throws: WebError.tooLarge) { try chunked.feed(Data("9\r\n".utf8)) }
    #expect(throws: WebError.tooLarge) { try BodyReader(framing: .length(9), max: 8) }
    var open = try BodyReader(framing: .close, max: 4)
    #expect(throws: WebError.tooLarge) { try open.feed(Data("12345".utf8)) }
    var short = try BodyReader(framing: .length(4), max: 8)
    try short.feed(Data("ab".utf8))
    #expect(throws: WebError.malformed) { try short.finish() }
    var bad = try BodyReader(framing: .chunked, max: 8)
    #expect(throws: WebError.malformed) { try bad.feed(Data("zz\r\n".utf8)) }
}

@Test func headsAreParsedStrictly() throws {
    let text = "HTTP/1.1 200 OK\r\nContent-Type: text/HTML; charset=\"Windows-1251\"\r\nContent-Length: 3\r\n\r\nabc"
    let (head, start) = try #require(try HTTPWire.head(Data(text.utf8)))
    #expect(head.status == 200 && head.mediaType == "text/html" && head.charset == "windows-1251" && start == text.utf8.count - 3)
    #expect(try head.framing() == .length(3))
    #expect(try HTTPWire.head(Data("HTTP/1.1 200 OK\r\n".utf8)) == nil)
    #expect(throws: WebError.malformed) { try HTTPWire.head(Data("SMTP 220 hi\r\n\r\n".utf8)) }
    let twoLengths = HTTPHead(status: 200, headers: [("content-length", "3"), ("content-length", "4")])
    #expect(throws: WebError.malformed) { try twoLengths.framing() }
    let gzip = HTTPHead(status: 200, headers: [("transfer-encoding", "gzip, chunked")])
    #expect(throws: WebError.malformed) { try gzip.framing() }
    #expect(throws: WebError.invalidURL) {
        try HTTPWire.request(target: "/", host: "a", headers: [("X", "a\r\nInjected: 1")])
    }
}

@Test func htmlBecomesMarkdown() {
    let page = """
    <html><head><title> The &amp; Title </title><style>p{}</style><script>alert("<p>x</p>")</script></head>
    <body><nav><a href="/menu">Menu</a></nav>
    <h1>Main <em>heading</em></h1><p>Some <b>bold</b> and <a href="/docs?a=1&amp;b=2">a link</a>.<br>Next line</p>
    <ul><li>one</li><li>two<ol><li>inner</li></ol></li></ul>
    <blockquote><p>quoted</p></blockquote>
    <pre><code>let x = 1
    let y = 2</code></pre>
    <table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>
    <img src="https://img.example/p.png" alt="[pic]"><img src="http://img.example/insecure.png" alt="no">
    <a href="javascript:alert(1)">bad</a><footer>legal</footer>
    """
    let document = HTMLText.markdown(page, base: URL(string: "https://site.example/a/b"))
    #expect(document.title == "The & Title")
    let expected = """
    # Main _heading_

    Some **bold** and [a link](https://site.example/docs?a=1&b=2).
    Next line

    - one
    - two
      1. inner

    > quoted

    ```
    let x = 1
    let y = 2
    ```

    | A | B |
    | --- | --- |
    | 1 | 2 |

    ![pic](https://img.example/p.png) bad
    """
    #expect(document.markdown == expected)
}

@Test func hostileHTMLStaysLinearAndCapped() {
    let deep = String(repeating: "<div><b><a href='x'>", count: 20_000) + "end"
    let start = ContinuousClock.now
    let document = HTMLText.markdown(deep, base: nil)
    #expect(document.markdown == "**end**")
    let unclosed = HTMLText.markdown("<script>" + String(repeating: "x", count: 100_000), base: nil)
    #expect(unclosed.markdown.isEmpty)
    let long = HTMLText.markdown(String(repeating: "<p>word word word</p>", count: 60_000), base: nil)
    #expect(long.markdown.count < HTMLText.maxOutput + 100 && long.markdown.hasSuffix("too long.]"))
    #expect(ContinuousClock.now - start < .seconds(20))
}

@Test func entitiesDecode() {
    #expect(Entities.decode("a &lt;b&gt; &#1046;&#x416; &unknown; &") == "a <b> ЖЖ &unknown; &")
}

@Test func pagesSplitAtParagraphsAndStayStable() {
    let text = (1...50).map { "Paragraph \($0) " + String(repeating: "x", count: 80) }.joined(separator: "\n\n")
    let (first, count) = WebText.page(text, number: 1, size: 1000)
    #expect(count > 4 && first.hasSuffix("\n\n") && first.count <= 1000)
    let all = (1...count).map { WebText.page(text, number: $0, size: 1000).text }.joined()
    #expect(all == text)
    #expect(WebText.page(text, number: 999, size: 1000).text == WebText.page(text, number: count, size: 1000).text)
}

@Test func charsetsFromTheHeaderOrTheMetaTag() {
    let cyrillic = "Привет".data(using: .windowsCP1251)!
    #expect(WebText.decode(cyrillic, charset: "windows-1251", html: false) == "Привет")
    let html = Data("<meta charset=\"windows-1251\">".utf8) + cyrillic
    #expect(WebText.decode(html, charset: nil, html: true).hasSuffix("Привет"))
}
