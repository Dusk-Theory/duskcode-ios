// Where the terminal appears: full screen on iPhone (compact width), a bottom panel of the
// workspace on iPad that the user resizes by dragging its top edge.
import DuskCore
import SwiftUI

extension View {
    /// Present the terminal while `open`. `show` opens a sheet of the workspace.
    func terminalHost(open: Binding<Bool>, vm: ChatViewModel, show: @escaping (Page) -> Void) -> some View {
        modifier(TerminalHost(open: open, vm: vm, show: show))
    }
}

private struct TerminalHost: ViewModifier {
    @Binding var open: Bool
    let vm: ChatViewModel
    let show: (Page) -> Void

    @Environment(\.horizontalSizeClass) private var width
    /// Height of the iPad panel, 120–720 as the desktop terminal of the original.
    @AppStorage("terminal_height") private var height = 320.0
    @GestureState private var drag: CGFloat = 0

    private static let heights: ClosedRange<CGFloat> = 120...720

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if open, width == .regular, let s = vm.state { dock(s) }
            }
            .fullScreenCover(isPresented: Binding(get: { open && width != .regular }, set: { if !$0 { open = false } })) {
                if let s = vm.state {
                    TerminalPanel(s: s, vm: vm, close: { open = false }, show: leave)
                        .background(Dusk.panel.ignoresSafeArea())
                        .overlay { CommandQuestion(vm: vm, setup: { leave(.settings) }) }
                }
            }
    }

    private func dock(_ s: Snapshot) -> some View {
        let shown = min(Self.heights.upperBound, max(Self.heights.lowerBound, height - drag))
        return VStack(spacing: 0) {
            Capsule()
                .fill(Dusk.muted.opacity(0.6))
                .frame(width: 44, height: 5)
                .frame(maxWidth: .infinity, minHeight: 16)
                .background(Dusk.surface)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation.height }
                    .onEnded { value in
                        height = min(Self.heights.upperBound, max(Self.heights.lowerBound, height - value.translation.height))
                    })
                .accessibilityLabel(uiString("resize_terminal", table: .terminal))
            TerminalPanel(s: s, vm: vm, close: { open = false }, show: show)
        }
        .frame(height: shown)
    }

    /// Leave the full-screen terminal for a sheet: the sheet belongs to the workspace under
    /// the cover, so it opens once the cover is gone.
    private func leave(_ page: Page) {
        open = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { show(page) }
    }
}
