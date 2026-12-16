import Testing
import UIKit
@testable import DuskCode

@MainActor
struct KeyboardWatchTests {
    /// Simulate a change in UIKit focus without opening a keyboard over the test host.
    private final class Input: UITextField {
        var simulatedFocus = false
        override var isFirstResponder: Bool { simulatedFocus }
        override func resignFirstResponder() -> Bool {
            simulatedFocus = false
            return true
        }
    }

    @Test func windowKeepsOnePassiveTap() throws {
        let window = UIWindow()
        KeyboardTap.install(in: window)
        KeyboardTap.install(in: window)
        let taps = window.gestureRecognizers?.compactMap { $0 as? KeyboardTap } ?? []
        #expect(taps.count == 1)
        let tap = try #require(taps.first)
        #expect(!tap.cancelsTouchesInView)
        #expect(!tap.delaysTouchesBegan)
        #expect(!tap.delaysTouchesEnded)
        #expect(tap.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()))
    }

    @Test func tapOnButtonResignsOnlyTheOriginalEditor() throws {
        let window = UIWindow()
        KeyboardTap.install(in: window)
        let tap = try #require(window.gestureRecognizers?.compactMap { $0 as? KeyboardTap }.first)
        let field = Input()
        let next = Input()
        let button = UIButton()
        for view in [field, next, button] { window.addSubview(view) }
        field.simulatedFocus = true
        #expect(!tap.begin(on: field, at: .zero))
        #expect(!tap.begin(on: next, at: .zero))
        #expect(tap.begin(on: button, at: .zero))
        tap.dismissEditor()
        #expect(!field.simulatedFocus)
        #expect(!tap.begin(on: button, at: .zero))

        field.simulatedFocus = true
        #expect(tap.begin(on: button, at: .zero))
        field.simulatedFocus = false
        next.simulatedFocus = true
        tap.dismissEditor()
        #expect(next.simulatedFocus)
    }

    @Test func editingSurfacesAndTheirChildrenKeepTheKeyboard() {
        let screen = TerminalScreen()
        let secret = UITextField()
        secret.isSecureTextEntry = true
        for input: UIView in [secret, UITextView(), KeyTextView(), screen.view, screen.keys] {
            let child = UIView()
            input.addSubview(child)
            #expect(KeyboardTap.isInput(input, at: .zero))
            #expect(KeyboardTap.isInput(child, at: .zero))
        }
    }

    @Test func hostingViewProtectsOnlyTheVisibleFieldArea() {
        let host = UIView()
        let rect = CGRect(x: 10, y: 30, width: 240, height: 50)
        let point = CGPoint(x: 20, y: 40)
        for area: UIView in [UITextField(frame: rect), KeyboardInputArea.Area(frame: rect)] {
            host.addSubview(area)
            #expect(KeyboardTap.isInput(host, at: point))
            #expect(!KeyboardTap.isInput(host, at: .zero))
            area.isHidden = true
            #expect(!KeyboardTap.isInput(host, at: point))
            area.removeFromSuperview()
        }
    }
}
