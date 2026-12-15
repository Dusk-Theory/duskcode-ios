// The terminal surface: the scrollback in a read-only UITextView (selection across blocks,
// copy, find) with the prompt line placed right after the last line of text, inside the
// same scrolling surface, as in a real terminal.
import DuskCore
import DuskShell
import SwiftUI
import UIKit

struct TerminalView: UIViewRepresentable {
    let console: Console
    /// Manual commands run in a-Shell.
    let termux: Bool
    let seconds: Int
    /// Bumped by the find button.
    let findRequest: Int
    /// Stop the model's command (ends its turn); manual runs stop through the console.
    let stopTool: () -> Void
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ScrollbackView {
        let view = ScrollbackView()
        let coordinator = context.coordinator
        coordinator.view = view
        view.prompt.field.delegate = coordinator
        view.prompt.field.addTarget(coordinator, action: #selector(Coordinator.edited), for: .editingChanged)
        view.prompt.field.onKey = { [weak coordinator] in coordinator?.handle($0) }
        view.prompt.field.onLargePaste = { [weak coordinator] in coordinator?.refusePaste() }
        view.keys.onKey = { [weak coordinator] in coordinator?.press($0) }
        view.prompt.field.onControlChange = { [weak view] in view?.keys.showControl($0) }
        DispatchQueue.main.async { view.prompt.field.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: ScrollbackView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let session = console.session
        if coordinator.themeID != TerminalPalette.themeID {
            coordinator.themeID = TerminalPalette.themeID
            coordinator.revision = -1
            view.applyTheme()
        }
        if coordinator.revision != session.revision {
            coordinator.revision = session.revision
            view.show(coordinator.renderer.render(session))
        }
        view.prompt.setPrefix(console.busy ? NSAttributedString()
            : ScrollbackText.promptPrefix(user: true, environment: environmentName(termux), folder: console.folder))
        let field = view.prompt.field
        if field.markedTextRange == nil, field.text != console.draft { field.text = console.draft }
        if coordinator.findRequest != findRequest {
            coordinator.findRequest = findRequest
            view.findInteraction?.presentFindNavigator(showingReplace: false)
        }
    }

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: TerminalView?
        weak var view: ScrollbackView?
        let renderer = ScrollbackText()
        var revision = -1
        var findRequest = 0
        var themeID = ""

        private var console: Console? { parent?.console }
        private var field: PromptField? { view?.prompt.field }

        @objc func edited() {
            console?.draft = field?.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            guard let parent, !parent.console.busy else { return false }
            parent.console.draft = textField.text ?? ""
            parent.console.submit(termux: parent.termux, seconds: parent.seconds)
            textField.text = parent.console.draft
            return false
        }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            if let field, field.controlArmed, string.count == 1, let letter = string.lowercased().first, letter.isLetter {
                field.controlArmed = false
                handle(.control(letter))
                return false
            }
            let length = (textField.text ?? "").utf16.count - range.length + string.utf16.count
            return length <= Limits.command
        }

        /// A key of the key row.
        func press(_ key: KeyRow.Key) {
            guard let field else { return }
            switch key {
            case .escape: handle(.escape)
            case .tab: handle(.tab)
            case .control: field.controlArmed.toggle()
            case .left: field.move(-1)
            case .right: field.move(1)
            case .up: handle(.up)
            case .down: handle(.down)
            case .home: field.cursor = 0
            case .end: field.cursor = (field.text ?? "").utf16.count
            case .pageUp: view?.page(-1)
            case .pageDown: view?.page(1)
            case let .text(text): field.insertText(text)
            }
        }

        /// A terminal key from the hardware keyboard or the key row.
        func handle(_ key: TerminalKey) {
            guard let console, let field else { return }
            switch key {
            case .up: console.recallPrevious()
            case .down: console.recallNext()
            case .tab: complete()
            case .escape:
                if field.controlArmed { field.controlArmed = false } else { field.resignFirstResponder() }
            case .find: view?.findInteraction?.presentFindNavigator(showingReplace: false)
            case let .control(letter): control(letter, field: field, console: console)
            }
            if field.text != console.draft { field.text = console.draft }
        }

        private func control(_ letter: Character, field: PromptField, console: Console) {
            let count = (field.text ?? "").utf16.count
            let cursor = field.cursor
            switch letter {
            case "c":
                if console.busy { stop() } else { console.draft = "" }
                return
            case "l": console.clear()
            case "u": field.delete(0..<cursor)
            case "k": field.delete(cursor..<count)
            case "a": field.cursor = 0
            case "e": field.cursor = count
            case "d":
                if count == 0 { parent?.close() } else if cursor < count { field.delete(cursor..<cursor + 1) }
            case "w":
                let before = Array((field.text ?? "").utf16.prefix(cursor))
                var start = before.count
                while start > 0, before[start - 1] == 0x20 { start -= 1 }
                while start > 0, before[start - 1] != 0x20 { start -= 1 }
                field.delete(start..<cursor)
            default: break
            }
            console.draft = field.text ?? ""
        }

        private func stop() {
            guard let console else { return }
            if console.runningTool { parent?.stopTool() } else { console.cancel() }
        }

        private func complete() {
            guard let parent else { return }
            let console = parent.console
            let workspace = IOSSystemShell.workspace
            let folder = console.folder.isEmpty ? workspace : workspace.appending(path: console.folder, directoryHint: .isDirectory)
            let result = Completion.complete(console.draft, folder: folder, workspace: workspace, commands: ShellRouter.builtInCommands)
            console.draft = result.line
            if !result.candidates.isEmpty { console.note(result.candidates.joined(separator: "  ")) }
        }

        func refusePaste() {
            console?.note(uiString("paste_too_large", table: .terminal, PromptField.pasteLimit / 1024))
        }
    }
}

/// The scrolling surface: text plus the prompt line after it.
final class ScrollbackView: UITextView {
    let prompt = PromptLine()
    let keys = KeyRow()

    init() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        isFindInteractionEnabled = true
        textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 4, right: 10)
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        dataDetectorTypes = []
        prompt.field.inputAccessoryView = keys
        addSubview(prompt)
        let tap = UITapGestureRecognizer(target: self, action: #selector(focusPrompt))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Wear the theme of `TerminalPalette`; the text is drawn again by the caller.
    func applyTheme() {
        backgroundColor = TerminalPalette.background
        indicatorStyle = TerminalPalette.dark ? .white : .black
        prompt.field.applyTheme()
        keys.applyTheme()
    }

    @objc private func focusPrompt() {
        if selectedRange.length == 0 { prompt.field.becomeFirstResponder() }
    }

    /// Replace the text, staying at the bottom if the user was there.
    func show(_ text: NSAttributedString) {
        let atBottom = contentOffset.y >= contentSize.height + adjustedContentInset.bottom - bounds.height - 48
        let offset = contentOffset
        attributedText = text
        layoutIfNeeded()
        if atBottom { scrollToEnd() } else { setContentOffset(offset, animated: false) }
    }

    /// Scroll the scrollback one screen up (-1) or down (1), as PgUp/PgDn do.
    func page(_ direction: Int) {
        let step = max(bounds.height - adjustedContentInset.top - adjustedContentInset.bottom - 48, 48)
        let top = -adjustedContentInset.top
        let bottom = max(top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        let y = min(max(contentOffset.y + CGFloat(direction) * step, top), bottom)
        setContentOffset(CGPoint(x: 0, y: y), animated: true)
    }

    func scrollToEnd() {
        let y = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        setContentOffset(CGPoint(x: 0, y: y), animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutManager.ensureLayout(for: textContainer)
        let line = layoutManager.extraLineFragmentRect
        let top = textContainerInset.top + (line.isEmpty && textStorage.length > 0
            ? layoutManager.usedRect(for: textContainer).maxY : line.minY)
        let height = TerminalPalette.font().lineHeight + 6
        prompt.frame = CGRect(x: textContainerInset.left + textContainer.lineFragmentPadding, y: top - 2,
                              width: bounds.width - textContainerInset.left - textContainerInset.right
                                  - 2 * textContainer.lineFragmentPadding,
                              height: height)
        let bottom = height + 12
        if contentInset.bottom != bottom { contentInset.bottom = bottom }
    }
}

/// `user@duskcode ~/project $ ` and the input.
final class PromptLine: UIView {
    let field = PromptField()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingHead
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [label, field])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setPrefix(_ text: NSAttributedString) {
        guard label.attributedText != text else { return }
        label.attributedText = text
        label.isHidden = text.length == 0
    }
}
