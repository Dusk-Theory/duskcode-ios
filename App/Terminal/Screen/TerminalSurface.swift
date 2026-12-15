// The terminal screen inside SwiftUI. The screen itself (`TerminalScreen`) lives as long as
// the console, so its scrollback outlasts the panel: each panel puts the one view into a
// fresh container. Below it, the find bar for the scrollback.
import SwiftUI
import UIKit

struct TerminalSurface: UIViewRepresentable {
    let console: Console
    /// Stop the model's command (ends its turn).
    let stopTool: () -> Void
    let close: () -> Void

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        let view = console.screen.view
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
        DispatchQueue.main.async { console.screen.focus() }
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        console.closeTerminal = close
        console.stopTool = stopTool
        // Read here so SwiftUI calls again when the theme changes.
        _ = ThemeStore.shared.theme.id
        console.screen.applyTheme()
    }
}

/// Find in the scrollback: the field, previous and next match, close.
struct TerminalFindBar: View {
    let screen: TerminalScreen
    let close: () -> Void

    @State private var text = ""
    @State private var missing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Glyph("magnifying_glass", size: 16, color: Dusk.muted)
                .padding(.leading, 12)
            TextField(uiString("find", table: .terminal), text: $text)
                .font(Dusk.mono(14))
                .foregroundStyle(missing ? Dusk.red : Dusk.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { find(backwards: true) }
                .onChange(of: text) { missing = false }
            ActionButton("arrow_up", label: uiString("find_previous", table: .terminal), tint: Dusk.muted) {
                find(backwards: true)
            }
            ActionButton("arrow_down", label: uiString("find_next", table: .terminal), tint: Dusk.muted) {
                find(backwards: false)
            }
            ActionButton("x", label: uiString("close", table: .common), tint: Dusk.muted) {
                screen.endFind()
                close()
            }
        }
        .frame(height: 44)
        .onAppear { focused = true }
    }

    /// Newest matches first: the first search goes up from the end.
    private func find(backwards: Bool) {
        missing = !screen.find(text, backwards: backwards)
    }
}
