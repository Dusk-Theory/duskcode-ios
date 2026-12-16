// The history drawer of the compact layout: it slides over nearly the whole screen and
// follows the finger, while the chat behind it dims slightly and blurs under a material.
import SwiftUI

struct SlidingDrawer<Content: View, Menu: View>: View {
    @Binding var open: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let menu: Menu

    /// How far the drawer is out while a finger moves it, 0...1; nil when settled.
    @State private var dragged: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - 48, 440)
            let progress = dragged ?? (open ? 1 : 0)
            ZStack(alignment: .leading) {
                content
                    .offset(x: reduceMotion ? 0 : 28 * progress)
                    .accessibilityHidden(progress > 0)
                if progress > 0 { scrim(progress).simultaneousGesture(closing(width)) }
                // Always laid out and only moved: inserting the list with a transition lets
                // its section headers animate on their own instead of with the drawer.
                menu
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Dusk.panel.ignoresSafeArea())
                    .compositingGroup()
                    .offset(x: (progress - 1) * width)
                    .allowsHitTesting(progress > 0)
                    .accessibilityHidden(progress == 0)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { settle(false) }
                if progress == 0 { edge(width) }
            }
            .animation(settling, value: open)
            .haptic(.snap, trigger: open)
            // A detent under the finger as the drawer passes halfway, either way.
            .haptic(trigger: dragged.map { $0 >= 0.5 }) { old, new in old != nil && new != nil ? .tick : nil }
        }
    }

    private var settling: Animation {
        reduceMotion ? Motion.still : Motion.panel
    }

    /// The chat behind: a light dim over a material, which blurs without re-rendering the
    /// transcript. A tap closes the drawer.
    private func scrim(_ progress: CGFloat) -> some View {
        Button { settle(false) } label: {
            ZStack {
                if !reduceTransparency { Rectangle().fill(.ultraThinMaterial) }
                Color.black.opacity(reduceTransparency ? 0.5 : 0.22)
            }
            .ignoresSafeArea()
        }
        .buttonStyle(.plain)
        .opacity(progress)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel(uiString("close_menu", table: .chat))
    }

    /// A strip along the leading edge: drag from it to pull the drawer out.
    private func edge(_ width: CGFloat) -> some View {
        Color.clear
            .frame(width: 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 10)
                .onChanged { drag in
                    if dragged == nil { Haptics.prepare(.snap) }
                    hideKeyboard()
                    dragged = min(1, max(0, drag.translation.width / width))
                }
                .onEnded { drag in settle(drag.predictedEndTranslation.width / width > 0.4) })
            .accessibilityHidden(true)
    }

    /// Dragging the dimmed chat back to the left closes the drawer; on the drawer itself a
    /// horizontal swipe belongs to the rows' actions.
    private func closing(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                dragged = 1 + min(0, drag.translation.width) / width
            }
            .onEnded { drag in
                guard dragged != nil else { return }
                settle(1 + drag.predictedEndTranslation.width / width > 0.6)
            }
    }

    private func settle(_ opened: Bool) {
        withAnimation(settling) {
            dragged = nil
            open = opened
        }
    }
}
