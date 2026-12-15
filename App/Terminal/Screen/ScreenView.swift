// SwiftTerm's terminal view with what the shell needs on top: the terminal's own answers to
// queries (cursor position, device attributes, window size) are kept apart from the user's
// keys, Cmd-F opens find, and a tap on an http(s) address in the text asks to open it.
import SwiftTerm
import UIKit

final class ScreenView: TerminalView {
    /// Bytes the terminal emulator itself sends back to the program (replies to queries).
    /// Only a program that has the keyboard may get them: at the prompt they would be typed
    /// into the command line.
    var onResponse: ([UInt8]) -> Void = { _ in }
    /// Cmd-F.
    var onFind: () -> Void = {}
    /// A tapped http(s) address.
    var onLink: (URL) -> Void = { _ in }

    override init(frame: CGRect, font: UIFont?) {
        super.init(frame: frame, font: font)
        let taps = gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer } ?? []
        // UIKit (iOS 26) aborts in -[UIGestureRecognizer _delayTouchesForEvent:inPhase:] when
        // a tap on this view is held back for SwiftTerm's tap recognizers; the view does not
        // handle raw touches, so nothing needs holding back.
        for tap in taps {
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
        }
        delaysContentTouches = false
        // Listen to SwiftTerm's own single tap (it waits for the double and triple taps to
        // fail) rather than adding a recognizer that would compete with its gestures.
        taps.first { $0.numberOfTapsRequired == 1 && $0.numberOfTouchesRequired == 1 }?
            .addTarget(self, action: #selector(tapped(_:)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func send(source: SwiftTerm.Terminal, data: ArraySlice<UInt8>) {
        onResponse(Array(data))
    }

    override var keyCommands: [UIKeyCommand]? {
        let find = UIKeyCommand(input: "f", modifierFlags: .command, action: #selector(findKey))
        find.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [find]
    }

    @objc private func findKey() { onFind() }

    // MARK: Links

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let url = link(at: gesture.location(in: self)) else { return }
        onLink(url)
    }

    /// The http(s) address written under `point` (content coordinates), if any. Addresses
    /// are looked for on the one row; one wrapped over two rows is not found.
    private func link(at point: CGPoint) -> URL? {
        let terminal = getTerminal()
        let size = getOptimalFrameSize().size
        guard terminal.cols > 0, terminal.rows > 0, size.width > 0, size.height > 0 else { return nil }
        let cell = CGSize(width: size.width / CGFloat(terminal.cols), height: size.height / CGFloat(terminal.rows))
        let row = Int((point.y - contentOffset.y) / cell.height)
        let column = Int(point.x / cell.width)
        guard let line = terminal.getLine(row: row) else { return nil }
        let text = line.translateToString(trimRight: true)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let utf16 = text.utf16
        let offset = utf16.index(utf16.startIndex, offsetBy: min(column, utf16.count), limitedBy: utf16.endIndex)
            .map { utf16.distance(from: utf16.startIndex, to: $0) } ?? 0
        for match in detector.matches(in: text, range: NSRange(location: 0, length: utf16.count))
            where NSLocationInRange(offset, match.range) {
            guard let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                continue
            }
            return url
        }
        return nil
    }
}
