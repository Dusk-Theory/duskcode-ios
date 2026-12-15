// The terminal keys above the software keyboard, laid out like Termux's default extra keys:
// two compact rows of equal keys, no scrolling. Ctrl-C stops a running command, as in Termux.
import UIKit

final class KeyRow: UIInputView {
    enum Key: Equatable {
        case escape, tab, control, left, right, up, down, home, end, pageUp, pageDown
        case text(String)
    }

    /// Termux's default rows; its ALT slot holds `|`, since the prompt line has no Alt bindings.
    private static let rows: [[Key]] = [
        [.escape, .text("/"), .text("-"), .home, .up, .end, .pageUp],
        [.tab, .control, .text("|"), .left, .down, .right, .pageDown],
    ]
    private static let rowHeight: CGFloat = 36

    var onKey: (Key) -> Void = { _ in }
    private var controlButton: UIButton?
    private var buttons: [UIButton] = []
    private var controlArmed = false

    init() {
        let height = Self.rowHeight * CGFloat(Self.rows.count) + 4
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: height), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let column = UIStackView()
        column.axis = .vertical
        column.distribution = .fillEqually
        column.translatesAutoresizingMaskIntoConstraints = false
        for keys in Self.rows {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            for key in keys {
                let button = Self.button(key)
                button.configurationUpdateHandler = { [weak self] in self?.paint($0) }
                button.addAction(UIAction { [weak self] _ in
                    Haptics.play(key == .control ? .arm : .key)
                    self?.onKey(key)
                }, for: .touchUpInside)
                button.addAction(UIAction { _ in Haptics.prepare(.key) }, for: .touchDown)
                if key == .control { controlButton = button }
                buttons.append(button)
                row.addArrangedSubview(button)
            }
            column.addArrangedSubview(row)
        }
        addSubview(column)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            column.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 2),
            column.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -2),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        applyTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Show whether Ctrl is armed.
    func showControl(_ armed: Bool) {
        controlArmed = armed
        controlButton?.setNeedsUpdateConfiguration()
    }

    /// Keys in the colours of the theme worn now.
    func applyTheme() {
        backgroundColor = TerminalPalette.background
        buttons.forEach { $0.setNeedsUpdateConfiguration() }
    }

    /// A key's colours: armed Ctrl in the accent, a pressed key lit, the rest bare text.
    private func paint(_ button: UIButton) {
        let armed = controlArmed && button === controlButton
        button.configuration?.baseForegroundColor = armed ? UIColor(Dusk.onAccent) : TerminalPalette.ink
        button.configuration?.background.backgroundColor = armed ? UIColor(Dusk.amber)
            : button.isHighlighted ? TerminalPalette.ink.withAlphaComponent(0.15) : .clear
    }

    private static func button(_ key: Key) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TerminalPalette.ink
        config.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        let (title, label) = Self.title(key)
        let arrow = [Key.left, .right, .up, .down].contains(key)
        let font = arrow ? UIFont.systemFont(ofSize: 20, weight: .medium)
            : UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
        config.titleLineBreakMode = .byClipping
        let button = UIButton(configuration: config)
        // The button clips its own background with continuous (G2) corners, which the
        // configuration's background corner radius does not promise.
        button.layer.cornerRadius = Corner.small.rawValue
        button.layer.cornerCurve = .continuous
        button.clipsToBounds = true
        button.accessibilityLabel = label
        return button
    }

    /// What the key shows and what VoiceOver reads.
    private static func title(_ key: Key) -> (String, String) {
        switch key {
        case .escape: ("ESC", "Escape")
        case .tab: ("TAB", "Tab")
        case .control: ("CTRL", "Control")
        case .left: ("←", uiString("key_left", table: .terminal))
        case .right: ("→", uiString("key_right", table: .terminal))
        case .up: ("↑", uiString("key_previous", table: .terminal))
        case .down: ("↓", uiString("key_next", table: .terminal))
        case .home: ("HOME", uiString("key_home", table: .terminal))
        case .end: ("END", uiString("key_end", table: .terminal))
        case .pageUp: ("PGUP", uiString("key_page_up", table: .terminal))
        case .pageDown: ("PGDN", uiString("key_page_down", table: .terminal))
        case let .text(text): (text, text)
        }
    }
}
