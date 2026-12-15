// The transcript: questions and answers, the answer being written, and the greeting of
// an empty chat. Follows the end unless the reader scrolls up; `jump` scrolls to a message.
import DuskCore
import SwiftUI

struct Conversation: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// Set to a message index to scroll there (the navigator's jump); reset to nil after.
    var jump: Binding<Int?> = .constant(nil)

    @Environment(\.zoom) private var zoom
    @Environment(\.pinching) private var pinching
    /// Stay at the end unless the reader has scrolled up to an earlier turn.
    @State private var follow = true
    @State private var atEnd = true
    @State private var last: CGRect?

    private static let space = "transcript"
    private static let bottom = "bottom"

    private var generating: Bool { s.generating == s.active }

    var body: some View {
        if s.messages.isEmpty {
            Welcome()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { viewport in
                ScrollViewReader { proxy in
                    transcript(viewport.size.height, proxy)
                }
            }
        }
    }

    private func transcript(_ height: CGFloat, _ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(s.messages) { message in
                    MessageRow(message: message, s: s, vm: vm)
                }
                if generating { LiveAnswer(s: s, vm: vm) }
                Color.clear.frame(height: 4).id(Self.bottom)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .background {
                GeometryReader { content in
                    let frame = content.frame(in: .named(Self.space))
                    Color.clear
                        .onChange(of: frame, initial: true) { _, frame in moved(frame, height, proxy) }
                }
            }
        }
        .coordinateSpace(name: Self.space)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("messages")
        .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
        .onChange(of: s.partial) { settle(proxy) }
        .onChange(of: generating) { settle(proxy) }
        .onChange(of: height) { settle(proxy) }
        .onChange(of: zoom) { settle(proxy) }
        .onChange(of: s.messages.count) {
            // A question just sent is always shown, wherever the reader was.
            if generating, s.partial.isEmpty, s.messages.last?.role == "user" { follow = true }
            settle(proxy)
        }
        .onChange(of: jump.wrappedValue) { _, index in
            guard let index else { return }
            jump.wrappedValue = nil
            guard s.messages.indices.contains(index) else { return }
            follow = false
            withAnimation { proxy.scrollTo(s.messages[index].id, anchor: .top) }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if !follow, !atEnd {
                    ActionButton("arrow_down", label: uiString("jump_latest", table: .chat)) {
                        follow = true
                        withAnimation { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                    }
                    .background(Dusk.raised, in: Circle())
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .padding(8)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .animation(.easeOut(duration: 0.15), value: follow || atEnd)
        }
    }

    /// The content moved or changed size. `frame` is the content in the scroll view's space:
    /// `minY` falls as the reader goes down, `maxY - height` is what is left below.
    private func moved(_ frame: CGRect, _ height: CGFloat, _ proxy: ScrollViewProxy) {
        let old = last
        last = frame
        let end = frame.maxY - height <= 8
        let resized = old.map { abs($0.height - frame.height) >= 0.5 } ?? true
        if end {
            if !follow { follow = true }
        } else if let old, !resized, frame.minY - old.minY > 1, !pinching {
            // Same content, further from the end: the reader scrolled up.
            if follow { follow = false }
        } else if follow, resized, !pinching {
            // A parsed reply can be taller than the provisional text.
            proxy.scrollTo(Self.bottom, anchor: .bottom)
        }
        if atEnd != end { atEnd = end }
    }

    private func settle(_ proxy: ScrollViewProxy) {
        if follow, !pinching { proxy.scrollTo(Self.bottom, anchor: .bottom) }
    }
}
