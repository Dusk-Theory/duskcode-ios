// The composer's text field: a UITextView, because SwiftUI's editor cannot tell a hardware
// Return from a software one or see marked (IME) text. Return sends from a hardware keyboard,
// Shift-Return and the software keyboard's Return start a line, ⌘Return sends; while marked
// text is open Return only commits it. A long paste becomes a chip. Grows to `maxLines`.
import SwiftUI
import UIKit

struct ComposerField: UIViewRepresentable {
    @Binding var text: String
    /// The caret as a UTF-16 offset, for the `@` and `/` menus.
    @Binding var cursor: Int
    @Binding var height: CGFloat
    @Binding var focused: Bool
    let maxLines: Int
    let keys: Keys

    /// What the field asks of the composer. Each returns true when it took the key.
    struct Keys {
        var send: () -> Void
        var paste: (String) -> Bool
        /// A picture on the pasteboard: true when it was attached.
        var pasteImage: () -> Bool = { false }
        var tab: () -> Bool
        var escape: () -> Void
        var upOnEmpty: () -> Bool
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> KeyTextView {
        let view = KeyTextView()
        view.delegate = context.coordinator
        view.owner = context.coordinator
        view.backgroundColor = .clear
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16))
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        view.textContainer.lineFragmentPadding = 4
        view.isScrollEnabled = false
        view.autocorrectionType = .default
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.accessibilityIdentifier = "draft"
        view.accessibilityLabel = uiString("ask_code", table: .composer)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: KeyTextView, context: Context) {
        context.coordinator.parent = self
        view.textColor = UIColor(Dusk.ink)
        view.tintColor = UIColor(Dusk.amber)
        view.keyboardAppearance = ThemeStore.shared.theme.dark ? .dark : .light
        if view.text != text, view.markedTextRange == nil {
            view.text = text
            let caret = min(cursor, (text as NSString).length)
            view.selectedRange = NSRange(location: caret, length: 0)
        }
        context.coordinator.applyFocus(to: view)
        context.coordinator.measure(view)
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerField

        init(_ parent: ComposerField) {
            self.parent = parent
        }

        func textViewDidChange(_ view: UITextView) {
            if parent.text != view.text { parent.text = view.text }
            measure(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            let caret = view.selectedRange.location
            if parent.cursor != caret {
                Task { @MainActor in self.parent.cursor = caret }
            }
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            syncFocus(from: view)
        }

        func textViewDidEndEditing(_ view: UITextView) {
            syncFocus(from: view)
        }

        /// A keyboard frame change may redraw the composer before UIKit's focus change
        /// reaches SwiftUI. Never let the old binding reopen a dismissed keyboard.
        private var syncingFocus = false

        private func syncFocus(from view: UITextView) {
            syncingFocus = true
            Task { @MainActor in
                self.parent.focused = view.isFirstResponder
                self.syncingFocus = false
            }
        }

        func applyFocus(to view: UITextView) {
            guard !syncingFocus, view.window != nil, parent.focused != view.isFirstResponder else { return }
            Task { @MainActor in
                guard !self.syncingFocus, view.window != nil, self.parent.focused != view.isFirstResponder else { return }
                if self.parent.focused { view.becomeFirstResponder() } else { view.resignFirstResponder() }
            }
        }

        /// The height of the text up to `maxLines`; past it the field scrolls.
        func measure(_ view: UITextView) {
            guard view.bounds.width > 0 else { return }
            let line = view.font?.lineHeight ?? 20
            let insets = view.textContainerInset.top + view.textContainerInset.bottom
            let limit = ceil(line * CGFloat(parent.maxLines) + insets)
            let fitting = ceil(view.sizeThatFits(CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height)
            let next = min(max(fitting, ceil(line + insets)), limit)
            view.isScrollEnabled = fitting > limit
            if abs(parent.height - next) > 0.5 {
                Task { @MainActor in self.parent.height = next }
            }
        }
    }
}

/// A text view that reads hardware keys before it types them.
final class KeyTextView: UITextView {
    weak var owner: ComposerField.Coordinator?
    /// Keys taken on press, so their release is not passed on either.
    private var taken: Set<UIKeyboardHIDUsage> = []

    override func layoutSubviews() {
        super.layoutSubviews()
        owner?.measure(self)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = Set<UIPress>()
        for press in presses {
            if let key = press.key, take(key) {
                taken.insert(key.keyCode)
            } else {
                rest.insert(press)
            }
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = passOn(presses)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = passOn(presses)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    override func paste(_ sender: Any?) {
        if owner?.parent.keys.pasteImage() == true { return }
        if let text = UIPasteboard.general.string, owner?.parent.keys.paste(text) == true { return }
        super.paste(sender)
    }

    /// Paste is offered for pictures too: they become attachments.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    private func passOn(_ presses: Set<UIPress>) -> Set<UIPress> {
        presses.filter { press in
            guard let code = press.key?.keyCode, taken.contains(code) else { return true }
            taken.remove(code)
            return false
        }
    }

    /// Whether the composer handles `key` instead of the text view.
    private func take(_ key: UIKey) -> Bool {
        guard let keys = owner?.parent.keys else { return false }
        let flags = key.modifierFlags.intersection([.shift, .command, .control, .alternate])
        switch key.keyCode {
        case .keyboardReturnOrEnter, .keypadEnter:
            // Marked text: Return commits the composition and must never send.
            guard markedTextRange == nil, flags.isEmpty || flags == .command else { return false }
            keys.send()
            return true
        case .keyboardTab:
            return flags.isEmpty && keys.tab()
        case .keyboardEscape:
            guard markedTextRange == nil else { return false }
            keys.escape()
            return true
        case .keyboardUpArrow:
            return flags.isEmpty && text.isEmpty && keys.upOnEmpty()
        default:
            return false
        }
    }
}
