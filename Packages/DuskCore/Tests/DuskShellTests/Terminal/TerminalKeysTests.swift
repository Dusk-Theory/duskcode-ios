import Foundation
import Testing
@testable import DuskShell

@Suite struct TerminalKeysTests {
    private func bytes(_ key: TerminalKey, app: Bool = false, control: Bool = false) -> String {
        String(decoding: TerminalKeys.bytes(for: key, applicationCursor: app, control: control), as: UTF8.self)
    }

    @Test func cursorKeysFollowTheCursorMode() {
        #expect(bytes(.up) == "\u{1B}[A")
        #expect(bytes(.down) == "\u{1B}[B")
        #expect(bytes(.right) == "\u{1B}[C")
        #expect(bytes(.left) == "\u{1B}[D")
        #expect(bytes(.home) == "\u{1B}[H")
        #expect(bytes(.end) == "\u{1B}[F")
        #expect(bytes(.up, app: true) == "\u{1B}OA")
        #expect(bytes(.left, app: true) == "\u{1B}OD")
        #expect(bytes(.home, app: true) == "\u{1B}OH")
        #expect(bytes(.end, app: true) == "\u{1B}OF")
    }

    @Test func otherKeys() {
        #expect(bytes(.escape) == "\u{1B}")
        #expect(bytes(.tab) == "\t")
        #expect(bytes(.enter) == "\r")
        #expect(bytes(.backspace) == "\u{7F}")
        #expect(bytes(.delete) == "\u{1B}[3~")
        #expect(bytes(.pageUp) == "\u{1B}[5~")
        #expect(bytes(.pageDown, app: true) == "\u{1B}[6~")
        #expect(bytes(.text("/")) == "/")
        #expect(bytes(.text("日")) == "日")
    }

    @Test func controlCombos() {
        #expect(bytes(.text("c"), control: true) == "\u{3}")
        #expect(bytes(.text("C"), control: true) == "\u{3}")
        #expect(bytes(.text("["), control: true) == "\u{1B}")
        #expect(bytes(.text("-"), control: true) == "\u{1F}")
        #expect(bytes(.text("|"), control: true) == "|")
        #expect(bytes(.control("d")) == "\u{4}")
        // Cursor and page keys carry xterm's Ctrl modifier, in either cursor mode.
        #expect(bytes(.left, control: true) == "\u{1B}[1;5D")
        #expect(bytes(.up, app: true, control: true) == "\u{1B}[1;5A")
        #expect(bytes(.pageUp, control: true) == "\u{1B}[5;5~")
        #expect(TerminalKeys.controlByte("?") == 0x7F)
        #expect(TerminalKeys.controlByte("é") == nil)
    }

    @Test func decodesWhatItEncodes() {
        let keys: [TerminalKey] = [.up, .down, .left, .right, .home, .end, .delete, .pageUp, .pageDown,
                                   .tab, .enter, .backspace, .control("c"), .text("ls -la")]
        for app in [false, true] {
            let stream = keys.flatMap { TerminalKeys.bytes(for: $0, applicationCursor: app) }
            #expect(TerminalKeys.decode(stream) == keys)
        }
        #expect(TerminalKeys.decode(Array("\u{1B}[1;5C".utf8)) == [.right])
        #expect(TerminalKeys.decode(Array("\u{1B}[1~\u{1B}[4~".utf8)) == [.home, .end])
        #expect(TerminalKeys.decode(Array("\u{1B}x".utf8)) == [.escape, .text("x")])
        #expect(TerminalKeys.decode(Array("\u{1B}[M !!".utf8)) == [.text(" !!")])
        #expect(TerminalKeys.decode([0xFF, 0x41]) == [.text("\u{FFFD}A")])
    }
}
