import Combine
import SwiftUI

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
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let screen = (note.object as? UIScreen)?.bounds
                shown = (screen.map { $0.intersection(frame).height } ?? frame.height) > 120
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                shown = false
            }
        #else
        content
        #endif
    }
}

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
