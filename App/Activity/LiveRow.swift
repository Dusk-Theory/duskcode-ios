// The last row of the transcript while a turn runs (the original's working row): what the
// turn does now, then how long it has run, the tokens it used and which step it is on, in
// tabular figures so nothing moves as the numbers tick. The words swap (`SwapText`);
// "Thinking" has a light passing through it.
import DuskCore
import SwiftUI

struct LiveRow: View {
    let words: LiveWords
    let started: Date
    /// Tokens the turn used; nil before any call reported usage.
    let spent: Int?
    /// The step under way: the steps done, plus one.
    let step: Int

    @Environment(\.zoom) private var zoom

    /// What the words say, and whether they shimmer.
    private struct Shown: Equatable {
        let text: String
        let thinking: Bool
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ProgressView().controlSize(.small).tint(Dusk.iris).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                SwapText(shown) { shown in
                    if shown.thinking {
                        ShimmerText(text: shown.text)
                    } else {
                        Text(shown.text).foregroundStyle(Dusk.ink)
                    }
                }
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(counts(at: context.date))
                        .font(Dusk.text(12 * zoom, .medium))
                        .foregroundStyle(Dusk.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(Dusk.text(14 * zoom, .medium))
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(Dusk.iris.opacity(0.07), in: .rounded(.large))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("liveRow")
    }

    private var shown: Shown {
        switch words {
        case let .step(title): Shown(text: stepTitle(title), thinking: false)
        case .writing: Shown(text: uiString("writing", table: .activity), thinking: false)
        case let .thinking(thought): Shown(text: thought ?? uiString("thinking", table: .activity), thinking: true)
        case let .agents(count): Shown(text: uiPlural("agents_at_work", count: count, table: .activity), thinking: true)
        }
    }

    /// "3m 04s · 10.6M tokens · step 46"
    private func counts(at now: Date) -> String {
        var fields = [clock(Int64(max(0, now.timeIntervalSince(started)) * 1000))]
        if let spent { fields.append(uiString("token_count", table: .activity, shortCount(spent))) }
        fields.append(uiString("step_number", table: .activity, "\(step)"))
        return fields.joined(separator: " · ")
    }
}
