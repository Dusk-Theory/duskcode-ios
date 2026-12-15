// One row of the transcript: the user's bubble with its time and status, or the answer under
// its "Worked for" row; and the answer being written (`vm.turnStarted`).
import DuskCore
import SwiftUI

struct MessageRow: View {
    let item: TranscriptItem
    let s: Snapshot
    let vm: ChatViewModel

    var body: some View {
        let message = item.message
        VStack(alignment: .leading, spacing: 0) {
            if item.user {
                Bubble(item: item, url: vm.sourceURL)
                    .arrives(sentDate(message).map { -$0.timeIntervalSinceNow < 2 } ?? false)
                    .messageMenu(message, s: s, vm: vm)
                    .swipeToQuote { vm.quote(message.content) }
                if !item.steps.isEmpty {
                    TurnActivity(steps: item.steps)
                    StepImages(steps: item.steps, s: s)
                }
            } else {
                TurnActivity(steps: item.steps, elapsed: message.elapsed, detail: message.detail)
                    .swipeToQuote { vm.quote(message.content) }
                StepImages(steps: item.steps, s: s)
                ResponseText(raw: message.content, s: s, vm: vm)
                    .padding(.top, 2)
                    .messageMenu(message, s: s, vm: vm)
                if item.lastAnswer {
                    MessageActions(message: message, s: s, vm: vm)
                } else {
                    Spacer().frame(height: 18)
                }
            }
        }
        .id(message.id)
    }
}

/// The user's message on the right, Telegram-like: the time and a check inside, a tail on
/// the last of a group.
private struct Bubble: View {
    let item: TranscriptItem
    let url: (Attachment) -> URL?

    @Environment(\.zoom) private var zoom

    var body: some View {
        let round = Corner.bubble.rawValue
        let shape = UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: round,
                                           bottomTrailingRadius: item.joined ? round : 5, topTrailingRadius: round,
                                           style: .continuous)
        VStack(alignment: .trailing, spacing: 2) {
            if !item.message.attachments.isEmpty {
                AttachmentGallery(attachments: item.message.attachments, url: url)
                    .padding(.bottom, item.message.content.isEmpty ? 0 : 4)
            }
            if !item.message.content.isEmpty {
                Text(item.message.content)
                    .font(Dusk.text(16 * zoom))
                    .lineSpacing(Dusk.lineGap(16, 23) * zoom)
                    .foregroundStyle(Dusk.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 4) {
                if let date = sentDate(item.message) {
                    Text(date.formatted(.dateTime.hour().minute().locale(AppLanguage.shared.locale)))
                }
                Text(item.answered ? "✓✓" : "✓")
                    .accessibilityLabel(uiString(item.answered ? "answered" : "sent", table: .chat))
            }
            .font(Dusk.text(11 * zoom))
            .monospacedDigit()
            .foregroundStyle(item.answered ? Dusk.amber : Dusk.muted)
        }
        .padding(.horizontal, 13)
        .padding(.top, 9)
        .padding(.bottom, 6)
        .background(Dusk.amber.opacity(0.13), in: shape)
        .overlay(shape.strokeBorder(Dusk.amber.opacity(0.18), lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560 * zoom, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .padding(.bottom, item.joined ? 3 : 14)
    }
}

/// The answer being written: its live "Worked for" row, then the text as it grows.
struct LiveAnswer: View {
    let s: Snapshot
    let vm: ChatViewModel

    var body: some View {
        let question = s.messages.last { $0.role == "user" }
        let command = s.command.flatMap { $0.message == question?.id ? $0 : nil }
        let started = vm.turnStarted ?? Date(timeIntervalSinceNow: -Double(s.elapsed) / 1000)
        TurnActivity(steps: question?.actions ?? [], started: started, liveTokens: s.usage.live,
                     current: command.map { LiveStep(command: $0, status: status($0)) })
        if !s.partial.isEmpty { ResponseText(raw: s.partial, s: s, vm: vm, streaming: true) }
    }

    private func status(_ command: Command) -> String {
        if vm.console.reviewed?.id == command.id { return uiString("review_pending", table: .activity) }
        return vm.console.runningTool ? uiString("running", table: .common) : uiString("waiting_command", table: .activity)
    }
}

extension View {
    /// Drag the message to the left to quote it in the draft. Runs beside the transcript's
    /// own scrolling and acts only on a clearly sideways drag.
    func swipeToQuote(_ quote: @escaping () -> Void) -> some View {
        modifier(SwipeToQuote(quote: quote))
    }
}

private struct SwipeToQuote: ViewModifier {
    let quote: () -> Void

    @State private var offset: CGFloat = 0
    private let reach: CGFloat = 56

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay(alignment: .trailing) {
                if offset < -8 {
                    Glyph(symbol: "arrowshape.turn.up.left.fill", size: 18,
                          color: offset <= -reach ? Dusk.amber : Dusk.muted)
                        .opacity(min(1, -offset / reach))
                        .offset(x: 34)
                        .accessibilityHidden(true)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { drag in
                        let sideways = abs(drag.translation.width) > abs(drag.translation.height) * 2
                        guard sideways, drag.translation.width < 0 else { return }
                        offset = max(-reach - 12, drag.translation.width * 0.6)
                    }
                    .onEnded { _ in
                        if offset <= -reach {
                            Haptics.play(.tap)
                            quote()
                        }
                        withMotion(Motion.pressUp) { offset = 0 }
                    }
            )
            .haptic(trigger: offset <= -reach) { _, past in past ? .threshold : nil }
            .accessibilityAction(named: uiString("quote", table: .chat), quote)
    }
}
