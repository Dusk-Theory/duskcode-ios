// The transcript as a messenger: the user's bubbles on the right, answers full width (D11),
// day separators, the answer being written, and the greeting of an empty chat.
// Follows the end unless the reader scrolls up; jumps land by message id (`ChatNavigation`).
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
    /// Messages the reader has seen at the end; the rest count as unread on the jump button.
    @State private var seen = 0

    private static let space = "transcript"
    private static let bottom = "bottom"

    private var generating: Bool { s.generating == s.active }

    var body: some View {
        if s.messages.isEmpty && !generating {
            Welcome(chat: s.active)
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
        let navigation = ChatNavigation.shared
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(TranscriptLayout.days(s.messages, live: generating)) { day in
                    Section {
                        ForEach(day.items) { item in
                            MessageRow(item: item, s: s, vm: vm)
                                .background(FlashTint(on: item.id == navigation.flash))
                                .background(FindTint(id: item.id))
                                .onAppear { navigation.visible = item.id }
                        }
                    } header: {
                        if let date = day.date { DaySeparator(date: date) }
                    }
                }
                if generating { LiveAnswer(s: s, vm: vm).arrives(vm.turnStarted.map { -$0.timeIntervalSinceNow < 2 } ?? false) }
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
        .onAppear {
            seen = s.messages.count
            proxy.scrollTo(Self.bottom, anchor: .bottom)
        }
        .onChange(of: s.partial) { settle(proxy) }
        .onChange(of: generating) { settle(proxy) }
        .haptic(trigger: generating && !s.partial.isEmpty) { _, writing in writing ? .firstToken : nil }
        .haptic(trigger: generating) { _, running in running || !finished ? nil : .complete }
        .onChange(of: height) { settle(proxy) }
        .onChange(of: zoom) { settle(proxy) }
        .onChange(of: s.messages.count) {
            // A question just sent is always shown, wherever the reader was.
            if generating, s.partial.isEmpty, s.messages.last?.role == "user" { follow = true }
            if follow || atEnd { seen = s.messages.count }
            settle(proxy)
        }
        .onChange(of: jump.wrappedValue) { _, index in
            guard let index else { return }
            jump.wrappedValue = nil
            if s.messages.indices.contains(index) { navigation.jump(to: s.messages[index].id) }
        }
        .onChange(of: navigation.target, initial: true) { _, target in
            // A jump into another chat waits for that chat's transcript, which takes it.
            guard let target, s.messages.contains(where: { $0.id == target }) else { return }
            navigation.target = nil
            follow = false
            // After this transcript's own first scroll to the end.
            Task { @MainActor in withMotion(Motion.smooth) { proxy.scrollTo(target, anchor: .center) } }
        }
        .overlay(alignment: .bottomTrailing) {
            ZStack {
                if !follow, !atEnd { latest(proxy) }
            }
            .motion(Motion.snappy, value: follow || atEnd)
        }
    }

    /// The jump to the newest message, with the count of messages that came meanwhile.
    private func latest(_ proxy: ScrollViewProxy) -> some View {
        let unread = max(0, s.messages.count - seen)
        return ActionButton("arrow_down", label: uiString("jump_latest", table: .chat)) {
            follow = true
            seen = s.messages.count
            withMotion(Motion.smooth) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
        }
        .background(Dusk.raised, in: Circle())
        .overlay(Circle().strokeBorder(Dusk.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
        .overlay(alignment: .topTrailing) {
            if unread > 0 {
                Text(unread > 99 ? "99+" : "\(unread)")
                    .font(Dusk.text(11, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Dusk.onAccent)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .contentTransition(.numericText())
                    .motion(Motion.snappy, value: unread)
                    .background(Dusk.amber, in: Capsule())
                    .offset(x: 4, y: -4)
                    .accessibilityLabel(uiString("unread", table: .chat, unread))
            }
        }
        .padding(12)
        .entrance(.pop)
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
            if seen != s.messages.count { seen = s.messages.count }
        } else if let old, !resized, frame.minY - old.minY > 1, !pinching {
            // Same content, further from the end: the reader scrolled up.
            if follow { follow = false }
        } else if follow, resized, !pinching {
            // A parsed reply can be taller than the provisional text.
            proxy.scrollTo(Self.bottom, anchor: .bottom)
        }
        if atEnd != end { atEnd = end }
    }

    /// The turn that just ended left an answer: it was neither stopped nor failed.
    private var finished: Bool {
        guard vm.error == nil, let last = s.messages.last, last.role == "assistant" else { return false }
        return last.detail != DuskError.stopped.code
    }

    private func settle(_ proxy: ScrollViewProxy) {
        if follow, !pinching { proxy.scrollTo(Self.bottom, anchor: .bottom) }
    }
}

/// The tint a jumped-to message wears for a moment; it appears without motion under
/// Reduce Motion.
private struct FlashTint: View {
    let on: Bool

    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        RoundedRectangle.rounded(.medium)
            .fill(Dusk.amber.opacity(on ? 0.16 : 0))
            .padding(.horizontal, -8)
            .animation(still ? nil : .easeOut(duration: 0.4), value: on)
            .allowsHitTesting(false)
    }
}

/// The day scrolls with the messages so its label never covers the first visible line.
private struct DaySeparator: View {
    let date: Date

    @Environment(\.zoom) private var zoom

    var body: some View {
        Text(label)
            .font(Dusk.text(12 * zoom, .medium))
            .foregroundStyle(Dusk.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Dusk.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Dusk.line, lineWidth: 1))
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private var label: String {
        let calendar = Calendar.current
        let locale = AppLanguage.shared.locale
        if calendar.isDateInToday(date) { return uiString("today", table: .chat) }
        if calendar.isDateInYesterday(date) { return uiString("yesterday", table: .chat) }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.wide).locale(locale))
        }
        return date.formatted(.dateTime.day().month(.wide).year().locale(locale))
    }
}
