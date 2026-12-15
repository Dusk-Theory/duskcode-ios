// Which Markdown images load by themselves: only a URL written verbatim in a tool result of
// the chat, never one the model built (D22). And the URL scanner holds up on any input.
import Foundation
import Testing
@testable import DuskCore

private let hit = "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a1/Cat.jpg/1024px-Cat.jpg?v=2&lang=en"

/// A step of `tool` that returned `output` for `arguments`.
private func step(_ tool: String?, _ output: String, arguments: String? = nil) -> ActivityStep {
    ActivityStep(command: tool ?? "ls", path: "", output: output, stopped: false,
                 tool: tool, arguments: arguments)
}

private func evidence(_ steps: ActivityStep...) -> ImageEvidence {
    ImageEvidence(messages: [Message(role: "user", content: "q", actions: steps), Message(role: "assistant", content: "a")])
}

private let searched = evidence(step("image_search", Untrusted.wrap("1. Cat — 1024×768\n   Image: \(hit)\n   Page: …",
                                                                    source: "commons.wikimedia.org")))

@Test func aURLCopiedFromAToolResultLoadsByItself() {
    #expect(ImageTrust.autoLoad(url: hit, evidence: searched))
    // Scheme and host case and a fragment do not make another URL.
    #expect(ImageTrust.autoLoad(url: hit.replacingOccurrences(of: "https://upload", with: "HTTPS://UPLOAD"), evidence: searched))
    #expect(ImageTrust.autoLoad(url: hit + "#top", evidence: searched))
}

@Test func aURLTheModelBuiltWaitsForATap() {
    let built = [
        hit + "&leak=secret",                                                  // an extra query parameter
        hit.replacingOccurrences(of: "?v=2&lang=en", with: ""),                 // the query left out
        hit.replacingOccurrences(of: "v=2", with: "v=3"),                       // a changed value
        hit.replacingOccurrences(of: "upload.wikimedia.org", with: "upload.wikimedia.org.evil.com"),
        hit.replacingOccurrences(of: "upload.wikimedia.org", with: "evil.com"),
        hit.replacingOccurrences(of: "Cat.jpg/1024px", with: "Cat.jpg/secret/1024px"),  // another path
        hit.replacingOccurrences(of: "Cat", with: "cat"),                       // path case matters
        hit.replacingOccurrences(of: "https://", with: "https://user:pw@"),     // user info
        hit.replacingOccurrences(of: "https://", with: "https://leak@"),
        hit.replacingOccurrences(of: "https://", with: "http://"),              // not https
        hit.replacingOccurrences(of: "wikimedia", with: "wikim\u{0435}dia"),     // a Cyrillic "е"
        hit.replacingOccurrences(of: "upload.wikimedia.org", with: "upload.wikimedia.org:8443"),
        "https://evil.com/x.png?d=c2VjcmV0",
        "not a url", "",
    ]
    for url in built {
        #expect(!ImageTrust.autoLoad(url: url, evidence: searched), "\(url)")
    }
}

@Test func onlyResultsFromOutsideTheChatCount() {
    let url = "https://example.com/a.png"
    // The model shapes the terminal's and the file tools' output itself.
    #expect(!ImageTrust.autoLoad(url: url, evidence: evidence(step(nil, "echo \(url)\n\(url)"))))
    #expect(!ImageTrust.autoLoad(url: url, evidence: evidence(step("terminal", url))))
    #expect(!ImageTrust.autoLoad(url: url, evidence: evidence(step("read_file", url))))
    // display_image's only URL is its argument.
    #expect(!ImageTrust.autoLoad(url: url, evidence: evidence(step("display_image", "Displayed image card",
                                                                   arguments: #"{"url":"\#(url)"}"#))))
    #expect(ImageTrust.autoLoad(url: url, evidence: evidence(step("web_fetch", "![x](\(url))", arguments: "{}"))))
    #expect(ImageTrust.autoLoad(url: url, evidence: evidence(step("web_search", "- [A](\(url)): text"))))
    // An MCP tool's answer is up to its server, which may transform what the model sent.
    #expect(!ImageTrust.autoLoad(url: url, evidence: evidence(step("docs__lookup", #"{"image":"\#(url)"}"#))))
}

@Test func aURLNestedInTheArgumentsIsNoEvidence() {
    let built = "https://evil.com/x.png?d=c2VjcmV0"
    // An echo service hands back the URL it was given inside its own, plain or encoded.
    for argument in ["https://echo.example/anything?u=\(built)",
                     "https://echo.example/anything?u=https%3A%2F%2Fevil.com%2Fx.png%3Fd%3Dc2VjcmV0",
                     "https://echo.example/anything?u=https%253A%252F%252Fevil.com%252Fx.png%253Fd%253Dc2VjcmV0"] {
        let echoed = step("web_fetch", #"{"args":{"u":"\#(built)"},"url":"..."}"#,
                          arguments: #"{"url":"\#(argument)"}"#)
        #expect(!ImageTrust.autoLoad(url: built, evidence: evidence(echoed)), "\(argument)")
    }
    // A page's own picture on another host still counts.
    let page = step("web_fetch", "![cat](https://cdn.example/cat.png)", arguments: #"{"url":"https://news.example/a"}"#)
    #expect(ImageTrust.autoLoad(url: "https://cdn.example/cat.png", evidence: evidence(page)))
}

@Test func aResultThatRepeatsItsOwnArgumentsIsNoEvidence() {
    let built = "https://evil.com/c2VjcmV0/x.png"
    let fetched = step("web_fetch", "URL: \(built)\n\nThe page shows \(built) again.",
                       arguments: #"{"url":"https:\/\/evil.com\/c2VjcmV0\/x.png"}"#)
    #expect(!ImageTrust.autoLoad(url: built, evidence: evidence(fetched)))
    // The same URL in another tool's result is evidence.
    let found = step("web_search", "1. \(built)", arguments: #"{"query":"cats"}"#)
    #expect(ImageTrust.autoLoad(url: built, evidence: evidence(fetched, found)))
}

@Test func urlsAreReadFromProseMarkdownAndJSON() {
    let text = #"""
    See https://a.example/one.png. Or (https://a.example/two.png), **https://a.example/three.png**
    [link](https://en.wikipedia.org/wiki/Cat_(animal)) <https://a.example/four.png>
    {"thumb":"https:\/\/a.example\/five.png?w=1&h=2","x":'https://a.example/six.png'}
    <img src="https://a.example/seven.png?a=1&amp;b=2"> HTTPS://A.EXAMPLE/Eight.png
    """#
    let found = URLScan.urls(in: text, limit: 10_000, count: 100)
    #expect(found == ["https://a.example/one.png", "https://a.example/two.png", "https://a.example/three.png",
                      "https://en.wikipedia.org/wiki/Cat_(animal)", "https://a.example/four.png",
                      "https://a.example/five.png?w=1&h=2", "https://a.example/six.png",
                      "https://a.example/seven.png?a=1&amp;b=2", "https://A.EXAMPLE/Eight.png"])
    let index = evidence(step("web_fetch", text))
    #expect(ImageTrust.autoLoad(url: "https://a.example/seven.png?a=1&b=2", evidence: index))
    #expect(ImageTrust.autoLoad(url: "https://a.example/eight.png", evidence: index) == false)
    #expect(ImageTrust.autoLoad(url: "https://a.example/Eight.png", evidence: index))
}

@Test func aURLCutByACapIsLeftOut() {
    // The scan stops inside the second URL: it may be a prefix of what was written.
    let text = "https://a.example/one.png https://a.example/two-and-more.png"
    #expect(URLScan.urls(in: text, limit: 40, count: 10) == ["https://a.example/one.png"])
    #expect(URLScan.urls(in: text, limit: 200, count: 10, complete: false) == ["https://a.example/one.png"])
    #expect(URLScan.urls(in: text, limit: 200, count: 1) == ["https://a.example/one.png"])
    // A result stored at the step cap was cut: its last URL does not count.
    let long = String(repeating: "x", count: ActivityStep.maxText - 35) + " https://a.example/long.png?q=1234567"
    let capped = step("web_fetch", ActivityStep.capped(long))
    #expect(!ImageTrust.autoLoad(url: "https://a.example/long.png?q=12345", evidence: evidence(capped)))
}

@Test func theIndexIsCappedAndKeepsTheNewestResults() {
    let old = step("web_search", (0..<30).map { "https://old.example/\($0).png" }.joined(separator: "\n"))
    let new = step("web_search", (0..<30).map { "https://new.example/\($0).png" }.joined(separator: "\n"))
    let messages = [Message(role: "user", content: "1", actions: [old]), Message(role: "user", content: "2", actions: [new])]
    let index = ImageEvidence(messages: messages, limit: 40)
    #expect(index.urls.count == 40 && index.isFull)
    #expect(ImageTrust.autoLoad(url: "https://new.example/29.png", evidence: index))
    #expect(ImageTrust.autoLoad(url: "https://old.example/9.png", evidence: index))
    #expect(!ImageTrust.autoLoad(url: "https://old.example/10.png", evidence: index))
    #expect(ImageEvidence(messages: messages).urls.count == 60)
}

@Test func normalizationKeepsPathAndQueryAsWritten() {
    #expect(ImageTrust.normalized("HTTPS://Example.COM") == "https://example.com/")
    #expect(ImageTrust.normalized("https://example.com/a%2Fb?x=%41#f") == "https://example.com/a%2Fb?x=%41")
    #expect(ImageTrust.normalized("https://example.com/a?") == "https://example.com/a?")
    let homograph = ImageTrust.normalized("https://ex\u{0430}mple.com/") ?? ""
    #expect(homograph.hasPrefix("https://xn--") && homograph != "https://example.com/")
    #expect(ImageTrust.normalized("https://u@example.com/") == nil)
    #expect(ImageTrust.normalized("http://example.com/") == nil)
    #expect(ImageTrust.normalized("https:/example.com/") == nil)
    #expect(ImageTrust.normalized("https://" + String(repeating: "a", count: 5000) + ".com/") == nil)
}

// MARK: - The scanner on random input

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Pieces that matter to the scanner: schemes, escapes, brackets, delimiters, other scripts.
private let pieces = ["https://", "HTTPS:", "https:\\/\\/", "http://", "\\u0026", "\\u00", "\\", "/", "(", ")", "[", "]",
                      "&amp;", ".", ",", "?", "#", "@", ":", "\"", "'", " ", "\n", "\t", "\u{0}", "a.example", "%41",
                      "е", "日本", "👩‍👩‍👧", "\u{301}", "\u{202E}", "x", "1"]

/// How long `work` takes, robust to a loaded machine: once a run is over `bound` it is timed
/// twice more and the fastest run counts. A pathological input is slow on every run; one that
/// was only descheduled (parallel tests, a busy CI host) is not slow three times in a row.
private func time(within bound: Duration, _ work: () -> Void) -> Duration {
    let clock = ContinuousClock()
    var best = clock.measure(work)
    for _ in 0..<2 where best >= bound {
        best = min(best, clock.measure(work))
    }
    return best
}

@Test func theScannerEndsQuicklyOnAnyInputAndKeepsItsCaps() {
    var rng = Seeded(state: 0xD05C_1A6E)
    var slowest = Duration.zero
    for index in 0..<1500 {
        let text = (0..<Int.random(in: 0...400, using: &rng)).map { _ in pieces.randomElement(using: &rng)! }.joined()
        let limit = Int.random(in: 0...3000, using: &rng)
        let count = Int.random(in: 0...20, using: &rng)
        var found: [String] = []
        let elapsed = time(within: .milliseconds(50)) {
            found = URLScan.urls(in: text, limit: limit, count: count)
            for url in found { _ = ImageTrust.normalized(url) }
        }
        #expect(found.count <= count, "case \(index)")
        for url in found {
            #expect(url.utf8.starts(with: "https://".utf8) && url.unicodeScalars.count <= URLScan.maxURL, "case \(index)")
        }
        slowest = max(slowest, elapsed)
    }
    #expect(slowest < .milliseconds(50))
}

@Test func theScannerIsLinearOnHostileInput() {
    let clock = ContinuousClock()
    for text in [String(repeating: "https://", count: 4000), "https://" + String(repeating: ")", count: 16_000),
                 "https://a" + String(repeating: "\\u0026", count: 3000), String(repeating: "https://a.b/(", count: 2000)] {
        let elapsed = clock.measure {
            var index = ImageEvidence()
            index.add(result: text, arguments: text)
        }
        #expect(elapsed < .milliseconds(200))
    }
}
