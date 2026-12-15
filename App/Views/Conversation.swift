// The transcript (questions, answers with
// ResponseText, agent activity, message actions), the streaming answer with its timer
// (`vm.turnStarted`), the empty-state greeting in `Dusk.serifItalic()`, plus the shared
// helpers below.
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

private struct MessageRow: View {
    let message: Message
    let s: Snapshot
    let vm: ChatViewModel

    @Environment(\.zoom) private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if message.role == "user" {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                   bottomTrailingRadius: 4, topTrailingRadius: 16)
                Text(message.content)
                    .font(Dusk.text(16 * zoom))
                    .lineSpacing(Dusk.lineGap(16, 23) * zoom)
                    .textSelection(.enabled)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 11)
                    .background(Dusk.amber.opacity(0.09), in: shape)
                    .overlay(shape.strokeBorder(Dusk.amber.opacity(0.16), lineWidth: 1))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.leading, 32)
            } else {
                Answer(message: message, s: s, vm: vm)
            }
            MessageActions(message: message, s: s, vm: vm)
            if message.role == "user" { AgentActivity(message: message, s: s, console: vm.console) }
        }
    }
}

/// The answer being written: a spinner until the first text, then the text as it grows.
private struct LiveAnswer: View {
    let s: Snapshot
    let vm: ChatViewModel

    @Environment(\.zoom) private var zoom

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let elapsed = vm.turnStarted.map { max(0, Int64(context.date.timeIntervalSince($0) * 1000)) } ?? s.elapsed
            if s.partial.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(Dusk.iris)
                    Text(uiString("responding", table: .chat, duration(elapsed)))
                        .font(Dusk.text(14 * zoom))
                        .monospacedDigit()
                        .foregroundStyle(Dusk.muted)
                }
            } else {
                Speaker(elapsed: elapsed, running: true)
            }
        }
        if !s.partial.isEmpty { ResponseText(raw: s.partial, s: s, vm: vm, streaming: true) }
    }
}

private struct Welcome: View {
    @Environment(\.zoom) private var zoom
    @Environment(\.keyboardShown) private var keyboard
    @State private var hour = Calendar.current.component(.hour, from: Date())

    var body: some View {
        if keyboard {
            Brand()
        } else {
            let greeting = switch hour {
            case 5...10: "morning"
            case 11...16: "afternoon"
            case 17...21: "evening"
            default: "night"
            }
            GeometryReader { area in
                ScrollView {
                    greetingColumn(greeting)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func greetingColumn(_ greeting: String) -> some View {
        VStack(spacing: 0) {
            Image("mark")
                .resizable()
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)
            Text(uiString(greeting, table: .chat))
                .font(Dusk.serifItalic(32 * zoom))
                .lineSpacing(Dusk.lineGap(32, 40) * zoom)
                .padding(.top, 20)
            Text(uiString("welcome", table: .chat))
                .font(Dusk.text(14 * zoom))
                .lineSpacing(Dusk.lineGap(14, 21) * zoom)
                .foregroundStyle(Dusk.muted)
                .padding(.top, 14)
        }
        .multilineTextAlignment(.center)
        .padding(20)
    }
}

/// "12.3 s" under a minute, "2 min 05 s" above (strings `seconds` and `minutes`).
func duration(_ ms: Int64) -> String {
    ms < 60000 ? uiString("seconds", table: .chat, Int(ms / 1000), Int(ms / 100 % 10)) : uiString("minutes", table: .chat, Int(ms / 60000), Int(ms / 1000 % 60))
}

/// The mark and how long the answer took, or is taking.
private struct Speaker: View {
    let elapsed: Int64?
    var running = false

    @Environment(\.zoom) private var zoom

    var body: some View {
        HStack(spacing: 8) {
            Image("mark")
                .resizable()
                .frame(width: 23, height: 23)
                .accessibilityHidden(true)
            Text(elapsed.map { uiString(running ? "responding" : "took", table: .chat, duration($0)) } ?? uiString("untimed", table: .chat))
                .font(Dusk.text(15 * zoom, .semibold))
                .monospacedDigit()
                .foregroundStyle(Dusk.iris)
        }
        .padding(.trailing, 8)
        .frame(minHeight: 42)
    }
}

private struct Answer: View {
    let message: Message
    let s: Snapshot
    let vm: ChatViewModel

    @Environment(\.zoom) private var zoom
    @State private var expanded = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
        } label: {
            HStack(spacing: 0) {
                Speaker(elapsed: message.elapsed)
                Glyph("caret_right", size: 14, color: Dusk.muted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .duskHover()
        .accessibilityIdentifier("detail")
        if expanded {
            Text(messageDetail(message.detail))
                .font(Dusk.text(13 * zoom))
                .foregroundStyle(Dusk.muted)
                .padding(.bottom, 10)
                .transition(.opacity)
        }
        ResponseText(raw: message.content, s: s, vm: vm)
            .padding(.top, 4)
    }
}

/// Light syntax colouring for code blocks.
func highlight(_ code: String) -> AttributedString {
    let keywords: Set<String> = ["val", "var", "by", "fun", "let", "return", "if", "else", "class", "fn", "import"]
    let pattern = #"("[^"\n]*"|\b(?:val|var|by|fun|let|return|if|else|class|fn|import)\b|\b\w+(?=\s*[(\{])|\b\d+\b)"#
    guard let syntax = try? NSRegularExpression(pattern: pattern) else { return AttributedString(code) }
    let text = code as NSString
    var result = AttributedString()
    var position = 0
    for match in syntax.matches(in: code, range: NSRange(location: 0, length: text.length)) {
        let range = match.range
        if range.location > position {
            result.append(AttributedString(text.substring(with: NSRange(location: position, length: range.location - position))))
        }
        let word = text.substring(with: range)
        let color: Color = if word.hasPrefix("\"") {
            Dusk.mint
        } else if word.first?.isNumber == true {
            Dusk.amber
        } else if keywords.contains(word) {
            Dusk.iris
        } else {
            Color(hex: 0x9CB7E6)
        }
        var piece = AttributedString(word)
        piece.foregroundColor = color
        result.append(piece)
        position = range.location + range.length
    }
    if position < text.length { result.append(AttributedString(text.substring(from: position))) }
    return result
}

/// A small copy icon that puts `text` on the pasteboard; `label` is its accessibility label.
struct CopyButton: View {
    let text: String
    let label: String

    @State private var copied = false

    var body: some View {
        ActionButton(copied ? "check" : "copy_simple", label: label, tint: copied ? Dusk.mint : Dusk.muted) {
            #if canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
            copied = true
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .milliseconds(1400))
            if !Task.isCancelled { copied = false }
        }
    }
}
