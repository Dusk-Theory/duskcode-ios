import DuskCore
import SwiftUI

/// 128000 as "128 000", in every language.
private func pretty(_ number: Int) -> String {
    let digits = String(abs(number))
    var out = ""
    for (index, digit) in digits.enumerated() {
        if index > 0, (digits.count - index) % 3 == 0 { out.append(" ") }
        out.append(digit)
    }
    return number < 0 ? "-" + out : out
}

extension Settings {
    /// Where the context window size came from, in words.
    var windowDescription: String {
        if autoLimit <= 0 { return uiString("window_unknown", table: .context) }
        if limitSource == "family" { return uiString("window_estimate", table: .context, pretty(autoLimit)) }
        return uiString("server_limit", table: .context, pretty(autoLimit))
    }
}

/// Page.context: what the next request is made of, and the history policy of the chat.
struct ContextPanel: View {
    let s: Snapshot
    let vm: ChatViewModel
    let run: (Request) -> Void
    @State private var policy: Policy

    init(s: Snapshot, vm: ChatViewModel, run: @escaping (Request) -> Void) {
        self.s = s
        self.vm = vm
        self.run = run
        _policy = State(initialValue: s.policy)
    }

    var body: some View {
        let usage = vm.estimate ?? s.usage
        let limit = s.settings.autoLimit
        let parts: [(label: String, count: Int, color: Color)] = [
            (uiString("system_instruction", table: .settings), usage.system, Dusk.amber),
            (uiString("tools", table: .context), usage.tools, Dusk.mint),
            ("MCP", usage.mcp, Dusk.muted),
            (uiString("history", table: .context), usage.history, Dusk.iris),
            (uiString("project_instructions", table: .projects), usage.project, Dusk.mint),
            (uiString("chat_notes", table: .context), usage.note, Dusk.amber),
            (uiString("tool_results", table: .context), usage.live, Dusk.secondary),
            (uiString("draft", table: .composer), usage.draft, Dusk.red),
        ]
        let total = usage.total
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(pretty(total))
                .font(Dusk.text(28, .semibold))
                .foregroundStyle(limit > 0 && total > limit ? Dusk.red : Dusk.ink)
            Text(limit > 0 ? uiString("tokens_limit", table: .context, pretty(limit)) : uiString("tokens", table: .context))
                .font(Dusk.text(16))
                .foregroundStyle(Dusk.secondary)
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        // With a known window the bar is the window: each part takes its share of it and the
        // rest is the empty track. Past the window the bar is full and red. An unknown window
        // shows the parts' shares of the total.
        let over = limit > 0 && total > limit
        let scale = limit > 0 ? limit : max(total, 1)
        GeometryReader { geometry in
            if over {
                Dusk.red
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        if part.count > 0 {
                            part.color.frame(width: geometry.size.width * CGFloat(part.count) / CGFloat(scale))
                        }
                    }
                }
            }
        }
        .frame(height: 10)
        .background(Dusk.raised)
        .clipShape(Capsule())
        .padding(.horizontal, 6)
        .padding(.vertical, 18)
        .accessibilityHidden(true)
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            HStack(spacing: 10) {
                Circle().fill(part.color).frame(width: 9, height: 9)
                Text(part.label).font(Dusk.text(16)).frame(maxWidth: .infinity, alignment: .leading)
                Text(pretty(part.count)).font(Dusk.text(16)).foregroundStyle(Dusk.secondary).monospacedDigit()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        }
        Hint(s.settings.windowDescription)
        if limit > 0 {
            let free = limit - total - usage.reserve
            Text(uiString("tokens_available", table: .context, pretty(free), pretty(usage.reserve)))
                .font(Dusk.text(14))
                .foregroundStyle(free < 0 ? Dusk.red : Dusk.mint)
                .padding(.horizontal, 6)
        }
        Hint(uiString("context_selection", table: .context, usage.omitted, usage.pinned))
        if let meter = reported { Hint(uiString("reported_usage", table: .diagnostics, meter.input, meter.output)) }

        SheetSection(uiString("context_history", table: .context))
        ForEach([0, 10, 3, -1], id: \.self) { turns in
            SheetOption(title: turns == 0 ? uiString("all_history", table: .context) : turns == -1 ? uiString("pins_only", table: .context) : uiPlural("last_turns", count: turns, table: .context),
                        selected: policy.turns == turns) { policy.turns = turns }
        }
        SheetToggle(title: uiString("auto_trim", table: .context),
                    enabled: Binding(get: { policy.threshold > 0 }, set: { policy.threshold = $0 ? 85 : 0 }))
        if policy.threshold > 0 {
            Hint(uiString("trim_at", table: .context, policy.threshold))
            Slider(value: Binding(get: { Double(policy.threshold) }, set: { policy.threshold = Int($0) }), in: 50...95, step: 5)
                .padding(.horizontal, 6)
                .accessibilityLabel(uiString("auto_trim", table: .context))
        }
        ContextSummary(s: s, vm: vm, policy: policy) { policy = $0 }
        SheetField(label: uiString("chat_notes", table: .context),
                   value: Binding(get: { policy.note }, set: { policy.note = String($0.prefix(Limits.noteCharacters)) }), multiline: true)
        Hint(uiString("context_policy_hint", table: .context))
        SaveButton(enabled: policy != s.policy) { run(.context(chat: s.active, policy: policy)) }
        Hint(uiString("context_hint", table: .context))
            .onChange(of: s.policy) { _, saved in policy = saved }
            .onChange(of: s.active) { policy = s.policy }
    }

    /// Token counts the provider reported for the last answer.
    private var reported: (input: String, output: String)? {
        guard let detail = s.messages.last(where: { $0.role == "assistant" })?.detail, detail.hasPrefix("dusk.meter:") else { return nil }
        let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        return parts.count == 4 ? (String(parts[1]), String(parts[2])) : nil
    }
}
