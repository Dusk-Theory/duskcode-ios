// The terminal screen of the session: one SwiftTerm view for the life of the app (its
// scrollback, 10 000 lines, survives closing the panel), the Termux key row above the
// keyboard, the theme's colours, and the view's events turned into calls the console
// handles. Every key, typed, pasted or tapped on the key row, leaves here as bytes through
// `onInput`; the console decides where they go.
import DuskShell
import SwiftTerm
import UIKit

@MainActor final class TerminalScreen {
    static let scrollback = 10_000

    let view: ScreenView
    let keys = KeyRow()

    /// Keys from the keyboard, the key row and pastes.
    var onInput: ([UInt8]) -> Void = { _ in }
    /// The emulator's replies to a program's queries.
    var onResponse: ([UInt8]) -> Void = { _ in }
    /// The size in cells changed.
    var onResize: (_ columns: Int, _ rows: Int) -> Void = { _, _ in }
    /// A link was tapped or opened by the program (OSC 8).
    var onLink: (URL) -> Void = { _ in }
    var onFind: () -> Void = {}

    private var themeID = ""
    private var delegate: Delegate?
    private var observers: [NSObjectProtocol] = []

    init() {
        view = ScreenView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), font: TerminalPalette.font())
        view.getTerminal().changeHistorySize(Self.scrollback)
        view.inputAccessoryView = keys
        view.accessibilityLabel = shellName
        let delegate = Delegate(screen: self)
        self.delegate = delegate
        view.terminalDelegate = delegate
        view.onResponse = { [weak self] in self?.onResponse($0) }
        view.onFind = { [weak self] in self?.onFind() }
        view.onLink = { [weak self] in self?.onLink($0) }
        keys.onKey = { [weak self] in self?.press($0) }
        applyTheme()
        followReduceMotion()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followReduceMotion() }
            },
            // A letter typed with CTRL armed on the key row spends it (SwiftTerm resets it).
            center.addObserver(forName: .terminalViewControlModifierReset, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keys.showControl(false) }
            },
        ]
    }

    // MARK: Output

    /// Text from the shell itself (prompt, echo, notes), with its own CR LF.
    func write(_ text: String) {
        guard !text.isEmpty else { return }
        view.feed(text: text)
    }

    /// Raw output of a typed command; every LF gets its CR, as a tty would add.
    func write(output bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        view.feed(byteArray: TerminalText.crlf(bytes)[...])
    }

    /// Clear the screen and the scrollback.
    func clear() {
        write("\u{1B}[H\u{1B}[2J\u{1B}[3J")
    }

    // MARK: State the console asks for

    var columns: Int { view.getTerminal().cols }
    var cursorColumn: Int { view.getTerminal().getCursorLocation().x }
    /// A full-screen program switched to the alternate screen (vim, less, top).
    var isAlternate: Bool { view.getTerminal().isCurrentBufferAlternate }

    /// Scroll the scrollback a screen up (-1) or down (1).
    func page(_ direction: Int) {
        if direction < 0 { view.pageUp() } else { view.pageDown() }
    }

    /// Find `text` in the scrollback, upwards from the end or the last match.
    @discardableResult
    func find(_ text: String, backwards: Bool) -> Bool {
        guard !text.isEmpty else { return false }
        let found = backwards ? view.findPrevious(text) : view.findNext(text)
        // The match is shown as a selection, which SwiftTerm does not always redraw at once.
        view.setNeedsDisplay(view.bounds)
        return found
    }

    func endFind() {
        view.clearSearch()
    }

    func focus() {
        _ = view.becomeFirstResponder()
    }

    func hideKeyboard() {
        _ = view.resignFirstResponder()
    }

    // MARK: Theme

    /// Wear the theme worn now, if it changed.
    func applyTheme() {
        guard themeID != TerminalPalette.themeID else { return }
        themeID = TerminalPalette.themeID
        view.nativeBackgroundColor = TerminalPalette.background
        view.nativeForegroundColor = TerminalPalette.ink
        view.installColors(TerminalPalette.ansi)
        view.caretColor = TerminalPalette.cursor
        view.selectedTextBackgroundColor = TerminalPalette.cursor.withAlphaComponent(0.35)
        view.backgroundColor = TerminalPalette.background
        view.keyboardAppearance = TerminalPalette.dark ? .dark : .light
        view.indicatorStyle = TerminalPalette.dark ? .white : .black
        keys.applyTheme()
    }

    /// A steady cursor when Reduce Motion is on.
    private func followReduceMotion() {
        view.getTerminal().setCursorStyle(UIAccessibility.isReduceMotionEnabled ? .steadyBlock : .blinkBlock)
    }

    // MARK: Key row

    private func press(_ key: KeyRow.Key) {
        let terminal = view.getTerminal()
        let raw = terminal.applicationCursor || isAlternate
        let control = view.controlModifier
        let mapped: TerminalKey
        switch key {
        case .control:
            view.controlModifier.toggle()
            keys.showControl(view.controlModifier)
            return
        case .pageUp, .pageDown:
            // Scrolls the scrollback, as SwiftTerm does for the hardware keys, unless a
            // full-screen program wants them.
            if !raw {
                page(key == .pageUp ? -1 : 1)
                return
            }
            mapped = key == .pageUp ? .pageUp : .pageDown
        case .escape: mapped = .escape
        case .tab: mapped = .tab
        case .left: mapped = .left
        case .right: mapped = .right
        case .up: mapped = .up
        case .down: mapped = .down
        case .home: mapped = .home
        case .end: mapped = .end
        case let .text(text): mapped = .text(text)
        }
        view.controlModifier = false
        keys.showControl(false)
        view.send(TerminalKeys.bytes(for: mapped, applicationCursor: terminal.applicationCursor, control: control))
    }

    /// SwiftTerm's delegate: a separate object, so the screen stays free of its protocol.
    private final class Delegate: @preconcurrency TerminalViewDelegate {
        weak var screen: TerminalScreen?

        init(screen: TerminalScreen) { self.screen = screen }

        @MainActor func send(source: TerminalView, data: ArraySlice<UInt8>) {
            screen?.onInput(Array(data))
        }

        @MainActor func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            screen?.onResize(newCols, newRows)
        }

        @MainActor func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { return }
            screen?.onLink(url)
        }

        // A program may not retitle the panel, move its folder or write the clipboard (OSC 52).
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
