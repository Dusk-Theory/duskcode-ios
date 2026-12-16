// The drawers of the compact layout: the history slides in from the leading edge over
// nearly the whole screen, the side panel from the trailing edge. Each follows the finger,
// while the chat behind it dims slightly and blurs under a material.
import SwiftUI

struct SlidingDrawer<Content: View, Menu: View>: View {
    @Binding var open: Bool
    /// The side the drawer comes from.
    var edge: HorizontalEdge = .leading
    var maxWidth: CGFloat = 440
    /// What VoiceOver calls the dimmed chat, which closes the drawer.
    var closeLabel = uiString("close_menu", table: .chat)
    /// A drag from the edge pulls the drawer out; off while another drawer covers the chat.
    var pullable = true
    @ViewBuilder let content: Content
    @ViewBuilder let menu: Menu

    /// How far the drawer is out while a finger moves it, 0...1; nil when settled.
    @State private var dragged: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// +1 when the drawer opens to the right, -1 to the left.
    private var sign: CGFloat { edge == .leading ? 1 : -1 }

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - 48, maxWidth)
            let progress = dragged ?? (open ? 1 : 0)
            ZStack(alignment: edge == .leading ? .leading : .trailing) {
                content
                    .offset(x: reduceMotion ? 0 : 28 * progress * sign)
                    .accessibilityHidden(progress > 0)
                if progress > 0 { scrim(progress).simultaneousGesture(closing(width)) }
                // Always laid out and only moved: inserting the list with a transition lets
                // its section headers animate on their own instead of with the drawer.
                menu
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Dusk.panel.ignoresSafeArea())
                    .compositingGroup()
                    .offset(x: (progress - 1) * width * sign)
                    .allowsHitTesting(progress > 0)
                    .accessibilityHidden(progress == 0)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { settle(false) }
                if progress == 0, pullable { pull(width) }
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
        .accessibilityLabel(closeLabel)
    }

    /// A strip along the drawer's edge: drag from it to pull the drawer out.
    private func pull(_ width: CGFloat) -> some View {
        Color.clear
            .frame(width: 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 10)
                .onChanged { drag in
                    if dragged == nil { Haptics.prepare(.snap) }
                    hideKeyboard()
                    dragged = min(1, max(0, drag.translation.width * sign / width))
                }
                .onEnded { drag in settle(drag.predictedEndTranslation.width * sign / width > 0.4) })
            .accessibilityHidden(true)
    }

    /// Dragging the dimmed chat back toward the edge closes the drawer; on the drawer
    /// itself a horizontal swipe belongs to the rows' actions.
    private func closing(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                dragged = 1 + min(0, drag.translation.width * sign) / width
            }
            .onEnded { drag in
                guard dragged != nil else { return }
                settle(1 + drag.predictedEndTranslation.width * sign / width > 0.6)
            }
    }

    private func settle(_ opened: Bool) {
        withAnimation(settling) {
            dragged = nil
            open = opened
        }
    }
}
