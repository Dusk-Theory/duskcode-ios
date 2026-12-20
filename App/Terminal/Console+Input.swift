// Where the terminal's keys go. ios_system has no tty driver, so the console plays its part:
// - at the prompt, the line editor edits the command line (history, Tab, Ctrl chords);
// - while a typed line runs, the editor echoes and edits a line for the program's stdin
//   (cooked input: `cat`, a REPL), Ctrl-C interrupts it and Ctrl-D ends its input;
// - while a program has the keyboard (it called startInteractive, switched to the alternate
//   screen, or reads the tty as less and ssh do), every byte goes to it raw, Ctrl-C and the
//   terminal's replies to its queries included, as a-Shell does;
// - while any other run shows, only Ctrl-C (stop) and paging work.
import DuskCore
import DuskShell
import Foundation

extension Console {
    /// Largest paste taken at the prompt or by a line editor, as the original's desktop
    /// terminal (`MAX_PASTE`).
    static let pasteLimit = 60 * 1024

    /// Connect the screen's events and show the first prompt; once, from `init`.
    func attachScreen() {
        screen.onInput = { [weak self] in self?.input($0) }
        screen.onResponse = { [weak self] in self?.response($0) }
        screen.onResize = { [weak self] columns, rows in
            self?.editor.columns = columns
            self?.terminal.resize(columns: columns, rows: rows)
        }
        screen.onLink = { [weak self] in self?.link = $0 }
        screen.onFind = { [weak self] in self?.findRequest += 1 }
        showPrompt()
    }

    /// A program, not the line editor, reads the keys now.
    private var programHasKeyboard: Bool {
        terminal.shell.rawInput || InteractiveMode.isOn || screen.isAlternate
    }

    func input(_ bytes: [UInt8]) {
        if let keyboard {
            if terminal.shell.rawInput && bytes == [3] {
                terminal.interrupt()
            } else if terminal.pagerActive {
                keyboard.send(bytes, toTTY: true)
            } else if programHasKeyboard {
                keyboard.send(bytes)
            } else if bytes.count > Self.pasteLimit {
                refusePaste()
            } else {
                lineForProgram(bytes, keyboard)
            }
        } else if busy {
            whileRunning(bytes)
        } else if bytes.count > Self.pasteLimit {
            refusePaste()
        } else {
            atPrompt(bytes)
        }
    }

    /// The emulator's reply to a query reaches only a program that has the keyboard; at the
    /// prompt or in a line editor it would be typed in as if the user had.
    private func response(_ bytes: [UInt8]) {
        guard let keyboard else { return }
        if terminal.pagerActive {
            keyboard.send(bytes, toTTY: true)
        } else if programHasKeyboard {
            keyboard.send(bytes)
        }
    }

    // MARK: Prompt

    /// A new prompt on a line of its own, with the line put aside earlier, if any.
    func showPrompt() {
        var out = screen.cursorColumn != 0 ? "\r\n" : ""
        let prompt = TerminalText.prompt(user: true, folder: folder)
        editor.columns = screen.columns
        out += editor.start(prompt: prompt.text, width: prompt.width)
        screen.write(out)
        if !draft.isEmpty {
            screen.write(editor.replace(draft))
            draft = ""
        }
    }

    /// The prompt again in place, after the folder changed.
    func redrawPrompt() {
        let line = editor.text
        let cursor = editor.cursor
        screen.write(editor.erase())
        let prompt = TerminalText.prompt(user: true, folder: folder)
        screen.write(editor.start(prompt: prompt.text, width: prompt.width))
        screen.write(editor.replace(line, cursor: cursor))
    }

    /// Take the prompt off the screen before another run shows; it comes back after it.
    func putPromptAside() {
        draft = editor.text
        screen.write(editor.erase())
    }

    /// Empty the screen and the scrollback (^L, the menu); a running program keeps running.
    func clear() {
        screen.clear()
        if !busy { screen.write(editor.redraw()) }
    }

    private func atPrompt(_ bytes: [UInt8]) {
        editor.columns = screen.columns
        let update = editor.feed(bytes)
        screen.write(update.output)
        for event in update.events {
            switch event {
            case let .submit(line):
                submit(line)
                // The rest of a pasted list waits for the user: one line runs at a time.
                return
            case .interrupt: showPrompt()
            case .endOfInput: closeTerminal()
            case .complete: complete()
            case .clearScreen: clear()
            case .previous:
                if let line = history.previous(editor.text) { screen.write(editor.replace(line)) }
            case .next:
                if let line = history.next() { screen.write(editor.replace(line)) }
            case let .page(direction): screen.page(direction)
            case .escape: screen.hideKeyboard()
            }
        }
    }

    /// Tab: complete the word before the cursor to a command or a file name in the folder.
    private func complete() {
        let workspace = IOSSystemShell.workspace
        let base = folder.isEmpty ? workspace : workspace.appending(path: folder, directoryHint: .isDirectory)
        let head = String(editor.line[..<editor.cursor])
        let tail = String(editor.line[editor.cursor...])
        let result = Completion.complete(head, folder: base, workspace: workspace, commands: terminal.shell.completions)
        if result.line != head {
            screen.write(editor.replace(result.line + tail, cursor: result.line.count))
        }
        if !result.candidates.isEmpty {
            screen.write(editor.note(result.candidates.joined(separator: "  ")))
        }
    }

    private func refusePaste() {
        let text = uiString("paste_too_large", table: .terminal, Self.pasteLimit / 1024)
        if keyboard == nil, !busy {
            screen.write(editor.note(text))
        } else {
            screen.write("\r\n" + text + "\r\n")
        }
    }

    // MARK: A running line

    /// Cooked input for a typed line: echo and edit here, send whole lines.
    private func lineForProgram(_ bytes: [UInt8], _ keyboard: ShellInput) {
        // The program may have printed its own prompt since the last line: start after it.
        if editor.line.isEmpty { editor.start(at: screen.cursorColumn) }
        editor.columns = screen.columns
        let update = editor.feed(bytes)
        screen.write(update.output)
        for event in update.events {
            switch event {
            case let .submit(line): keyboard.send(Array((line + "\n").utf8))
            case .interrupt: terminal.interrupt()
            case .endOfInput: keyboard.endOfInput()
            case let .page(direction): screen.page(direction)
            case .escape: screen.hideKeyboard()
            case .complete, .clearScreen, .previous, .next: break
            }
        }
    }

    /// Keys while a run without a keyboard shows: Ctrl-C stops it, paging scrolls.
    private func whileRunning(_ bytes: [UInt8]) {
        for key in TerminalKeys.decode(bytes) {
            switch key {
            case .control("c"):
                if runningTool { stopTool() } else { cancel() }
            case .pageUp: screen.page(-1)
            case .pageDown: screen.page(1)
            default: break
            }
        }
    }
}
