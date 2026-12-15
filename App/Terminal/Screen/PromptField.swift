// The input of the prompt line: one line of text with terminal keys. ↑/↓, Tab, Esc and the
// Ctrl chords work from a hardware keyboard (UIKeyCommand) and from the key row above the
// software keyboard, where Ctrl arms the next letter.
import UIKit

/// The keys the terminal handles itself.
enum TerminalKey: Equatable {
    case up, down, tab, escape, find
    /// Ctrl with a lowercase letter (c, l, u, a, e, d, k, w).
    case control(Character)
}

final class PromptField: UITextField {
    /// Largest paste accepted, as the original's desktop terminal (`MAX_PASTE`).
    static let pasteLimit = 60 * 1024

    /// A terminal key was pressed.
    var onKey: (TerminalKey) -> Void = { _ in }
    /// A paste over `pasteLimit` was refused.
    var onLargePaste: () -> Void = {}
    /// Ctrl on the key row is armed: the next letter typed is a chord.
    var controlArmed = false {
        didSet { onControlChange(controlArmed) }
    }
    var onControlChange: (Bool) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = TerminalPalette.font()
        backgroundColor = .clear
        borderStyle = .none
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        returnKeyType = .default
        accessibilityLabel = uiString("command", table: .terminal)
    }

    /// Text, cursor and keyboard in the colours of the theme worn now.
    func applyTheme() {
        textColor = TerminalPalette.ink
        tintColor = TerminalPalette.cursor
        keyboardAppearance = TerminalPalette.dark ? .dark : .light
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            command(UIKeyCommand.inputUpArrow, [], #selector(up)),
            command(UIKeyCommand.inputDownArrow, [], #selector(down)),
            command("\t", [], #selector(tab)),
            command(UIKeyCommand.inputEscape, [], #selector(escape)),
            command("f", .command, #selector(findKey)),
        ]
        for letter in "cluaedkw" {
            commands.append(command(String(letter), .control, #selector(chord(_:))))
        }
        return commands
    }

    private func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func up() { onKey(.up) }
    @objc private func down() { onKey(.down) }
    @objc private func tab() { onKey(.tab) }
    @objc private func escape() { onKey(.escape) }
    @objc private func findKey() { onKey(.find) }
    @objc private func chord(_ command: UIKeyCommand) {
        if let letter = command.input?.first { onKey(.control(letter)) }
    }

    override func paste(_ sender: Any?) {
        if let text = UIPasteboard.general.string, text.utf8.count > Self.pasteLimit {
            onLargePaste()
            return
        }
        super.paste(sender)
    }

    // MARK: Editing helpers for the chords

    /// Cursor offset from the start, in UTF-16 units.
    var cursor: Int {
        get { selectedTextRange.map { offset(from: beginningOfDocument, to: $0.start) } ?? (text ?? "").utf16.count }
        set {
            let clamped = max(0, min(newValue, (text ?? "").utf16.count))
            if let position = position(from: beginningOfDocument, offset: clamped) {
                selectedTextRange = textRange(from: position, to: position)
            }
        }
    }

    /// Move the cursor by `delta` characters (← →).
    func move(_ delta: Int) {
        guard let range = selectedTextRange,
              let position = position(from: range.start, offset: delta) else { return }
        selectedTextRange = textRange(from: position, to: position)
    }

    /// Delete `range` (UTF-16 offsets) of the text and leave the cursor at its start.
    func delete(_ range: Range<Int>) {
        guard let from = position(from: beginningOfDocument, offset: range.lowerBound),
              let to = position(from: beginningOfDocument, offset: range.upperBound),
              let span = textRange(from: from, to: to) else { return }
        replace(span, withText: "")
    }
}
