// The row of terminal keys above the software keyboard: keys a phone keyboard lacks or hides
// behind a second layer, and Stop.
import UIKit

final class KeyRow: UIInputView {
    enum Key: Equatable {
        case escape, tab, control, left, right, up, down, stop
        case text(String)
    }

    private static let keys: [Key] = [
        .escape, .tab, .control, .left, .right, .up, .down,
        .text("|"), .text("~"), .text("/"), .text("-"), .text("*"), .text(">"), .text("&"), .text("$"), .stop,
    ]

    var onKey: (Key) -> Void = { _ in }
    private var controlButton: UIButton?
    private var buttons: [(key: Key, button: UIButton)] = []

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 46), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        for key in Self.keys {
            let button = Self.button(key)
            button.addAction(UIAction { [weak self] _ in self?.onKey(key) }, for: .touchUpInside)
            if key == .control { controlButton = button }
            buttons.append((key, button))
            stack.addArrangedSubview(button)
        }
        addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 46),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -5),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Show whether Ctrl is armed.
    func showControl(_ armed: Bool) {
        controlButton?.configuration?.baseBackgroundColor = armed ? UIColor(Dusk.amber) : UIColor(Dusk.raised)
        controlButton?.configuration?.baseForegroundColor = armed ? UIColor(Dusk.onAccent) : TerminalPalette.ink
    }

    /// Keys in the colours of the theme worn now.
    func applyTheme() {
        for (key, button) in buttons {
            button.configuration?.baseBackgroundColor = key == .stop ? UIColor(Dusk.red).withAlphaComponent(0.25) : UIColor(Dusk.raised)
            button.configuration?.baseForegroundColor = key == .stop ? UIColor(Dusk.red) : TerminalPalette.ink
        }
    }

    private static func button(_ key: Key) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = key == .stop ? UIColor(Dusk.red).withAlphaComponent(0.25) : UIColor(Dusk.raised)
        config.baseForegroundColor = key == .stop ? UIColor(Dusk.red) : TerminalPalette.ink
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        let (title, label) = Self.title(key)
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: TerminalPalette.font()]))
        let button = UIButton(configuration: config)
        button.accessibilityLabel = label
        return button
    }

    /// What the key shows and what VoiceOver reads.
    private static func title(_ key: Key) -> (String, String) {
        switch key {
        case .escape: ("esc", "Escape")
        case .tab: ("tab", "Tab")
        case .control: ("ctrl", "Control")
        case .left: ("←", uiString("key_left", table: .terminal))
        case .right: ("→", uiString("key_right", table: .terminal))
        case .up: ("↑", uiString("key_previous", table: .terminal))
        case .down: ("↓", uiString("key_next", table: .terminal))
        case .stop: (uiString("stop", table: .common), uiString("stop", table: .common))
        case let .text(text): (text, text)
        }
    }
}
