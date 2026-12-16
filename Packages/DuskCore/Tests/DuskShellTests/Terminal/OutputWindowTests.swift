import Foundation
import Testing
@testable import DuskShell

private func marker(_ n: Int) -> String { "[\(n)]" }

@Suite struct OutputWindowTests {
    @Test func keepsShortOutputWhole() {
        var window = OutputWindow(capacity: 64)
        window.append(Data("hello ".utf8))
        window.append(Data("world".utf8))
        #expect(window.text(marker: marker) == "hello world")
        #expect(window.excerpt(limit: 100, marker: marker) == "hello world")
    }

    @Test func excerptKeepsHeadAndTailAndCountsTheRest() {
        var window = OutputWindow(capacity: 1000)
        window.append(Data(String(repeating: "a", count: 10).utf8))
        window.append(Data(String(repeating: "b", count: 10).utf8))
        #expect(window.excerpt(limit: 6, marker: marker) == "aaa[14]bbb")
    }

    @Test func boundsMemoryAndCountsDroppedCharacters() {
        var window = OutputWindow(capacity: 100)
        for _ in 0..<1000 { window.append(Data("0123456789".utf8)) }
        #expect(window.keptBytes <= 150)
        let text = window.text(marker: marker)
        #expect(text.hasPrefix(String(repeating: "0123456789", count: 5)))
        #expect(text.hasSuffix("0123456789"))
        // Every character is either kept or counted.
        let digits = text.filter(\.isNumber).count
        let counted = Int(text.split(separator: "[")[1].split(separator: "]")[0])!
        #expect(digits - String(counted).count + counted == 10_000)
    }

    @Test func neverSplitsACharacter() {
        var window = OutputWindow(capacity: 16)
        for _ in 0..<200 { window.append(Data("é日👩‍💻x".utf8)) }
        let text = window.text(marker: { _ in "|" })
        #expect(!text.contains("\u{FFFD}"))
        let excerpt = window.excerpt(limit: 4, marker: { _ in "|" })
        #expect(!excerpt.contains("\u{FFFD}"))
    }

    @Test func byteAtATimeMatchesOneChunk() {
        let input = Data(String(repeating: "ab日c", count: 300).utf8)
        var whole = OutputWindow(capacity: 64)
        whole.append(input)
        var bytes = OutputWindow(capacity: 64)
        for byte in input { bytes.append(Data([byte])) }
        #expect(whole.text(marker: marker).hasPrefix(bytes.text(marker: marker).prefix(20)))
        #expect(!bytes.text(marker: marker).contains("\u{FFFD}"))
    }
}
