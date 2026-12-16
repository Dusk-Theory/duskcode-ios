import Combine
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private struct KeyboardShownKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The software keyboard covers part of the screen.
    /// False with a hardware keyboard, which only shows a thin bar.
    var keyboardShown: Bool {
        get { self[KeyboardShownKey.self] }
        set { self[KeyboardShownKey.self] = newValue }
    }
}

private struct KeyboardWatch: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        content
            .environment(\.keyboardShown, shown)
            .background(KeyboardWindow())
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                if let visible = softwareKeyboard(note) { shown = visible }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                shown = false
            }
        #else
        content
        #endif
    }
}

#if canImport(UIKit)
@MainActor private func softwareKeyboard(_ note: Notification) -> Bool? {
    guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return nil }
    let screen = (note.object as? UIScreen)?.bounds
    return (screen.map { $0.intersection(frame).height } ?? frame.height) > 120
}

/// Keep the tap on the window: a full-screen cover can detach the workspace underneath it.
private struct KeyboardWindow: UIViewRepresentable {
    final class Anchor: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { KeyboardTap.install(in: window) }
        }
    }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {}
}

/// A SwiftUI field can give its label and padding the same tap action as its editor.
struct KeyboardInputArea: UIViewRepresentable {
    final class Area: UIView {}

    func makeUIView(context: Context) -> Area {
        let view = Area()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Area, context: Context) {}
}

final class KeyboardTap: UITapGestureRecognizer, UIGestureRecognizerDelegate {
    private weak var editor: UIView?

    static func install(in window: UIWindow) {
        guard window.gestureRecognizers?.contains(where: { $0 is KeyboardTap }) != true else { return }
        let tap = KeyboardTap(target: nil, action: nil)
        tap.addTarget(tap, action: #selector(dismissEditor))
        tap.delegate = tap
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.isEnabled = false
        window.addGestureRecognizer(tap)
        let center = NotificationCenter.default
        center.addObserver(tap, selector: #selector(frameChanged(_:)),
                           name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(tap, selector: #selector(hidden(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func frameChanged(_ note: Notification) {
        if let visible = softwareKeyboard(note), visible != isEnabled { isEnabled = visible }
    }

    @objc private func hidden(_ note: Notification) { isEnabled = false }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let hit = touch.view else { return false }
        return begin(on: hit, at: touch.location(in: hit))
    }

    func begin(on hit: UIView, at point: CGPoint) -> Bool {
        guard let window = hit.window, !Self.isInput(hit, at: point) else { return false }
        editor = Self.focusedInput(in: window)
        return editor != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    /// Only resign the original responder. A button or a focus transfer can already have
    /// given the keyboard to another editor by the time the tap completes.
    @objc func dismissEditor() {
        if let editor, editor.isFirstResponder, editor.window === view { editor.resignFirstResponder() }
    }

    private static func focusedInput(in view: UIView) -> UIView? {
        if view.isFirstResponder, view is UIKeyInput { return view }
        for child in view.subviews {
            if let editor = focusedInput(in: child) { return editor }
        }
        return nil
    }

    /// A touch may hit a text subview, the editor itself (including SwiftTerm), or
    /// a SwiftUI hosting view above the field. Check only children below the touch.
    static func isInput(_ hit: UIView, at point: CGPoint) -> Bool {
        var ancestor: UIView? = hit
        while let view = ancestor {
            if view is UIKeyInput || view is UIInputView { return true }
            ancestor = view.superview
        }
        return containsField(hit, at: point)
    }

    private static func containsField(_ view: UIView, at point: CGPoint) -> Bool {
        if view is KeyboardInputArea.Area || view is UIKeyInput { return true }
        for child in view.subviews where !child.isHidden && child.alpha > 0.01 {
            let local = child.convert(point, from: view)
            if child.bounds.contains(local), containsField(child, at: local) { return true }
        }
        return false
    }
}
#endif

extension View {
    /// Publishes `\.keyboardShown` to the views inside.
    func watchKeyboard() -> some View {
        modifier(KeyboardWatch())
    }
}

/// Put away the software keyboard.
@MainActor func hideKeyboard() {
    #if canImport(UIKit)
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
}
