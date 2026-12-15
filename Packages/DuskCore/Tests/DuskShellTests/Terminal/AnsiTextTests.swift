import Foundation
import Testing
@testable import DuskShell

private func lines(_ text: String) -> [AnsiLine] {
    var parser = AnsiParser()
    var out = parser.feed(text)
    if let last = parser.finish() { out.append(last) }
    return out
}

@Suite struct AnsiTextTests {
    @Test func appliesColoursAndResets() {
        let line = lines("a\u{1B}[1;31mred\u{1B}[0m b")[0]
        #expect(line.text == "ared b")
        #expect(line.runs.count == 3)
        #expect(line.runs[1].style == AnsiStyle(foreground: .palette(1), bold: true))
        #expect(line.runs[2].style == .plain)
    }

    @Test func readsExtendedColoursInBothForms() {
        let semicolons = lines("\u{1B}[38;5;208mx\u{1B}[48;2;1;2;3my")[0]
        #expect(semicolons.runs[0].style.foreground == .palette(208))
        #expect(semicolons.runs[1].style.background == .rgb(1, 2, 3))
        let colons = lines("\u{1B}[38:2::9:8:7mz")[0]
        #expect(colons.runs[0].style.foreground == .rgb(9, 8, 7))
    }

    @Test func appliesCarriageReturnBackspaceAndTab() {
        #expect(AnsiParser.plain("50%\r100%") == "100%")
        #expect(AnsiParser.plain("abc\u{8}\u{8}X") == "aXc")
        #expect(AnsiParser.plain("a\tb") == "a       b")
        #expect(AnsiParser.plain("one\r\ntwo\n") == "one\ntwo\n")
    }

    /// CWE-150: titles, clipboard writes, hyperlinks and cursor moves never pass through.
    @Test func dropsEverySequenceButSGR() {
        let hostile = "x\u{1B}]52;c;ZXZpbA==\u{7}\u{1B}]0;title\u{1B}\\\u{1B}[2J\u{1B}[10;10H\u{1B}P1$r\u{1B}\\\u{1B}(By\u{7}\u{0}"
        #expect(AnsiParser.plain(hostile) == "xy")
        #expect(AnsiParser.plain("\u{1B}]8;;https://e.invalid\u{1B}\\link\u{1B}]8;;\u{1B}\\") == "link")
        #expect(AnsiParser.plain("a\u{9B}31mb") == "a31mb")
    }

    @Test func dropsOversizedSequences() {
        let long = "\u{1B}[" + String(repeating: "1;", count: 200) + "31m"
        let line = lines(long + "x")[0]
        #expect(line.text == "x")
        #expect(line.runs[0].style == .plain)
        let many = "\u{1B}[" + Array(repeating: "1", count: AnsiParser.parameterLimit + 1).joined(separator: ";") + "m"
        #expect(lines(many + "y")[0].runs[0].style == .plain)
    }

    @Test func keepsUTF8SplitAcrossChunks() {
        var parser = AnsiParser()
        let bytes = Array("Привет\n".utf8)
        var out: [AnsiLine] = []
        for byte in bytes { out += parser.feed(Data([byte])) }
        #expect(out.map(\.text) == ["Привет"])
    }

    @Test func wrapsVeryLongLines() {
        let text = String(repeating: "a", count: AnsiParser.lineWidth + 5)
        #expect(lines(text).map(\.text.count) == [AnsiParser.lineWidth, 5])
    }

    /// Random bytes, heavy on ESC and controls: never crashes, plain output never has an
    /// escape or a control other than newline, and plain is idempotent.
    @Test func fuzzPlainHasNoControls() {
        let alphabet: [UInt8] = [0x1B, 0x5B, 0x5D, 0x3B, 0x6D, 0x07, 0x5C, 0x0D, 0x08, 0x09, 0x0A, 0x31, 0x33, 0x38, 0x41, 0x50, 0xC2, 0x9B, 0xD0, 0x9F]
        Property.check { rng, seed, index in
            let count = Int.random(in: 0...200, using: &rng)
            let bytes = (0..<count).map { _ in Bool.random(using: &rng) ? alphabet.randomElement(using: &rng)! : UInt8.random(in: 0...255, using: &rng) }
            let text = String(decoding: bytes, as: UTF8.self)
            let plain = AnsiParser.plain(text)
            let bad = plain.unicodeScalars.contains { ($0.value < 0x20 && $0 != "\n") || (0x7F..<0xA0).contains($0.value) }
            #expect(!bad, "seed \(seed) case \(index)")
            #expect(AnsiParser.plain(plain) == plain, "seed \(seed) case \(index)")
        }
    }
}
