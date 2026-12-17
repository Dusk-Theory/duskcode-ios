// One row of the transcript: the user's bubble with its time and status, a finished
// background job or a subagent's message, or the answer under its "Worked for" row; and
// the turn being worked (`vm.turnStarted`).
import DuskCore
import SwiftUI

struct MessageRow: View {
    let item: TranscriptItem
    let s: Snapshot
    let vm: ChatViewModel

    var body: some View {
        let message = item.message
        VStack(alignment: .leading, spacing: 0) {
            if message.isMail {
                if message.role == Message.job {
                    JobBlock(result: JobResult(message.content))
                } else {
                    AgentBlock(letter: AgentLetter.Read(message.content), s: s, vm: vm)
                }
                if !item.steps.isEmpty {
                    TurnActivity(parts: TurnParts(steps: item.steps).parts, s: s, vm: vm)
                    StepImages(steps: item.steps, s: s)
                }
            } else if item.user {
                Bubble(item: item, url: vm.sourceURL)
                    .arrives(sentDate(message).map { -$0.timeIntervalSinceNow < 2 } ?? false)
                    .messageMenu(message, s: s, vm: vm)
                    .swipeToQuote { vm.quote(message.content) }
                if !item.steps.isEmpty {
                    TurnActivity(parts: TurnParts(steps: item.steps).parts, s: s, vm: vm)
                    StepImages(steps: item.steps, s: s)
                }
            } else {
                TurnActivity(parts: TurnParts(steps: item.steps).parts, s: s, vm: vm,
                             elapsed: message.elapsed, detail: message.detail)
                    .swipeToQuote { vm.quote(message.content) }
                StepImages(steps: item.steps, s: s)
                ResponseText(raw: message.content, s: s, vm: vm)
                    .padding(.top, 2)
                    .messageMenu(message, s: s, vm: vm)
                if item.lastAnswer {
                    MessageActions(message: message, s: s, vm: vm)
                } else {
                    Spacer().frame(height: 26)
                }
            }
        }
        .id(message.id)
    }
}

/// Short questions hug their text. The time and status stay together at the trailing edge.
private struct Bubble: View {
    let item: TranscriptItem
    let url: (Attachment) -> URL?

    @Environment(\.zoom) private var zoom
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17

    var body: some View {
        let round = Corner.bubble.rawValue
        let shape = UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: round,
                                           bottomTrailingRadius: item.joined ? round : Corner.small.rawValue, topTrailingRadius: round,
                                           style: .continuous)
        VStack(alignment: .trailing, spacing: 4) {
            if !item.message.attachments.isEmpty {
                AttachmentGallery(attachments: item.message.attachments, url: url)
                    .padding(.bottom, item.message.content.isEmpty ? 0 : 4)
            }
            if !item.message.content.isEmpty {
                Text(item.message.content)
                    .font(Dusk.text(textSize * zoom))
                    .lineSpacing(Dusk.lineGap(textSize, textSize * 1.45) * zoom)
                    .foregroundStyle(Dusk.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 4) {
                if let date = sentDate(item.message) {
                    Text(date.formatted(.dateTime.hour().minute().locale(AppLanguage.shared.locale)))
                }
                Text(item.answered ? "✓✓" : "✓")
                    .foregroundStyle(item.answered ? Dusk.accent : Dusk.secondary)
                    .accessibilityLabel(uiString(item.answered ? "answered" : "sent", table: .chat))
            }
            .font(Dusk.text(12 * zoom, .medium))
            .monospacedDigit()
            .foregroundStyle(Dusk.secondary)
        }
        .padding(.horizontal, 15)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Dusk.accent.opacity(0.12), in: shape)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560 * zoom, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .padding(.bottom, item.joined ? 4 : 12)
    }
}

/// The turn being worked: its notes and groups of steps as they come, the text being
/// written, and the live row. Once that text reads as the answer (`TurnParts.folded`)
/// everything before it folds into the "Worked for" row, which still opens to it.
struct LiveAnswer: View {
    let s: Snapshot
    let vm: ChatViewModel

    var body: some View {
        // The turn's prompts: the question, or the finished jobs that began it, and those
        // that joined it since. Its steps are kept with the one it began with.
        let prompts = s.messages[TranscriptLayout.turnStart(s.messages[...])...]
        let steps = prompts.flatMap(\.actions)
        let ids = Set(prompts.map(\.id))
        let ours = { (command: Command?) in command.flatMap { ids.contains($0.message) ? $0 : nil } }
        let command = ours(s.command) ?? ours(s.running)
        let live = TurnParts(steps: steps, current: command, writing: s.partial)
        let current = command.map { LiveStep(command: $0, status: status($0)) }
        let started = vm.turnStarted ?? Date(timeIntervalSinceNow: -Double(s.elapsed) / 1000)
        VStack(alignment: .leading, spacing: 0) {
            if live.folded {
                TurnActivity(parts: live.parts, s: s, vm: vm, started: started, spent: s.spent, current: current)
                    .transition(.opacity)
            } else if !live.parts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    TurnPartsList(parts: live.parts, s: s, vm: vm, current: current)
                    if let current {
                        LiveCommand(step: current, toBackground: vm.canSendToBackground(current.command)
                            ? { vm.sendToBackground(current.command) } : nil)
                    }
                }
                .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))))
            }
            StepImages(steps: steps, s: s)
            if !live.writing.isEmpty {
                ResponseText(raw: live.writing, s: s, vm: vm, streaming: true)
                    .padding(.vertical, live.folded ? 2 : 6)
            }
            LiveRow(words: live.words(thought: s.thought, agentsAtWork: s.agentsAtWork), started: started, spent: s.spent,
                    step: steps.count + 1)
        }
        .motion(Motion.smooth, value: live.folded)
    }

    private func status(_ command: Command) -> String {
        if s.running?.id == command.id { return uiString("running", table: .common) }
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
