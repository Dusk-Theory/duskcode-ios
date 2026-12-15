import Foundation
import Testing
@testable import DuskShell

@Suite struct LineEditorTests {
    private func type(_ editor: inout LineEditor, _ text: String) -> LineEditor.Update {
        editor.feed(Array(text.utf8))
    }

    @Test func editsTheLineWithTheUsualKeys() {
        var editor = LineEditor()
        _ = editor.start(prompt: "$ ", width: 2)
        _ = type(&editor, "echo wrld")
        _ = type(&editor, "\u{1B}[D\u{1B}[D\u{1B}[D") // ← ← ←
        _ = type(&editor, "o")
        #expect(editor.text == "echo world")
        _ = type(&editor, "\u{1}") // Ctrl-A
        #expect(editor.cursor == 0)
        _ = type(&editor, "\u{1B}[F") // End
        _ = type(&editor, "\u{7F}\u{7F}") // backspace twice
        #expect(editor.text == "echo wor")
        _ = type(&editor, "\u{17}") // Ctrl-W
        #expect(editor.text == "echo ")
        _ = type(&editor, "x y\u{1}\u{1B}[3~") // Ctrl-A, Delete
        #expect(editor.text == "cho x y")
        _ = type(&editor, "\u{1B}OC\u{B}") // → (application mode), Ctrl-K
        #expect(editor.text == "c")
        _ = type(&editor, "\u{5}ab\u{1B}[H\u{15}") // Ctrl-E, text, Home, Ctrl-U
        #expect(editor.text == "cab")
        _ = type(&editor, "\u{5}\u{15}")
        #expect(editor.text.isEmpty)
    }

    @Test func returnSubmitsAndStartsOver() {
        var editor = LineEditor()
        _ = editor.start(prompt: "$ ", width: 2)
        let update = type(&editor, "ls -la\r")
        #expect(update.events == [.submit("ls -la")])
        #expect(update.output.hasSuffix("\r\n"))
        #expect(editor.text.isEmpty)
        // CR LF from a paste is one Return.
        #expect(type(&editor, "a\r\nb\r").events == [.submit("a"), .submit("b")])
    }

    @Test func controlKeysBecomeEvents() {
        var editor = LineEditor()
        _ = editor.start(prompt: "$ ", width: 2)
        #expect(type(&editor, "\u{4}").events == [.endOfInput])
        #expect(type(&editor, "\t\u{C}\u{1B}[A\u{1B}[B\u{10}\u{E}").events
            == [.complete, .clearScreen, .previous, .next, .previous, .next])
        #expect(type(&editor, "\u{1B}[5~\u{1B}[6~").events == [.page(-1), .page(1)])
        #expect(type(&editor, "\u{1B}").events == [.escape])
        let interrupt = type(&editor, "sleep\u{3}")
        #expect(interrupt.events == [.interrupt])
        #expect(interrupt.output.hasSuffix("^C\r\n"))
        #expect(editor.text.isEmpty)
        // Ctrl-D with text deletes under the cursor instead of ending input.
        _ = type(&editor, "ab\u{1}\u{4}")
        #expect(editor.text == "b")
    }

    @Test func keepsControlCharactersAndEscapesOutOfTheLine() {
        var editor = LineEditor(limit: 5)
        _ = editor.start(prompt: "$ ", width: 2)
        _ = type(&editor, "a\u{1B}[200~b\u{1B}[201~\u{0}\u{1C}")
        #expect(editor.text == "ab")
        _ = editor.replace("x\u{1B}y\u{85}z")
        #expect(editor.text == "xyz")
        _ = type(&editor, "123456")
        #expect(editor.text == "xyz12")
    }

    @Test func redrawsFromTheAnchor() {
        var editor = LineEditor(columns: 80)
        #expect(editor.start(prompt: "P> ", width: 3) == "P> ")
        // Typing at the end: back to the anchor, erase below, the line, the cursor placed.
        #expect(type(&editor, "ab").output.hasSuffix("\r\u{1B}[3C\u{1B}[Jab\r\u{1B}[5C"))
        let left = type(&editor, "\u{1B}[D").output
        #expect(left == "\r\u{1B}[3C\u{1B}[Jab\r\u{1B}[4C")
    }

    @Test func wrapsLongLinesAcrossRows() {
        var editor = LineEditor(columns: 10)
        _ = editor.start(prompt: "$ ", width: 2)
        // 2 + 8 columns fill the first row exactly: the cursor goes to the next row.
        let full = type(&editor, "abcdefgh").output
        #expect(full.hasSuffix("abcdefgh\r\n\r"))
        // One more character: row 1, column 1; Home goes up one row to column 2.
        _ = type(&editor, "i")
        let home = type(&editor, "\u{1}").output
        #expect(home.hasPrefix("\u{1B}[1A\r\u{1B}[2C\u{1B}[J"))
        #expect(home.hasSuffix("\u{1B}[1A\r\u{1B}[2C"))
        // Return from the start of the line moves down to the end first.
        let done = type(&editor, "\r").output
        #expect(done == "\u{1B}[1B\r\u{1B}[1C\r\n")
    }

    @Test func eraseAndRedrawKeepTheInput() {
        var editor = LineEditor()
        _ = editor.start(prompt: "$ ", width: 2)
        _ = type(&editor, "make")
        #expect(editor.erase() == "\r\u{1B}[J")
        #expect(editor.redraw().hasPrefix("$ \u{1B}[Jmake"))
        let note = editor.note("one  two")
        #expect(note.contains("\r\none  two\r\n$ "))
        #expect(editor.text == "make")
    }

    @Test func aProgramsPromptStaysOnScreen() {
        var editor = LineEditor()
        editor.start(at: 4) // after ">>> "
        let update = type(&editor, "1+1")
        #expect(update.output.hasPrefix("\r\u{1B}[4C\u{1B}[J1+1"))
        #expect(type(&editor, "\r").events == [.submit("1+1")])
    }

    @Test func measuresWideAndCombiningCharacters() {
        #expect(LineEditor.width("abc") == 3)
        #expect(LineEditor.width("日本") == 4)
        #expect(LineEditor.width("😀") == 2)
        #expect(LineEditor.width("e\u{301}") == 1)
    }

    @Test func randomInputNeverBreaksTheEditor() {
        var random = SplitMix64(seed: 42)
        for _ in 0..<200 {
            var editor = LineEditor(columns: Int(random.next() % 20) + 1, limit: 64)
            _ = editor.start(prompt: "$ ", width: 2)
            let bytes = (0..<Int(random.next() % 64)).map { _ in UInt8(truncatingIfNeeded: random.next()) }
            _ = editor.feed(bytes)
            #expect(editor.line.count <= 64)
            #expect((0...editor.line.count).contains(editor.cursor))
            #expect(editor.line.allSatisfy(LineEditor.printable))
        }
    }
}
