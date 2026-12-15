// One message of the transcript (the question, or the answer with its time and details,
// then the actions and the agent activity) and the answer being written with its timer
// (`vm.turnStarted`).
import DuskCore
import SwiftUI

struct MessageRow: View {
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
struct LiveAnswer: View {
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
