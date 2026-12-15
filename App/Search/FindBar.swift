// The find bar under the chat's top bar: the query, "n of m", the older and newer match
// (↑ ↓, Return goes to the older one, ⌘G and ⇧⌘G), and Close (Esc). Matching messages
// wear a tint in the transcript (`FindTint`) and the current one flashes on arrival.
import DuskCore
import SwiftUI

struct FindBar: View {
    @Bindable var find: FindState
    let messages: [Message]

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Glyph("magnifying_glass", size: 17, color: Dusk.muted)
                .padding(.leading, 14)
            TextField("", text: $find.query, prompt: Text(uiString("find_in_chat", table: .search)).foregroundStyle(Dusk.muted))
                .font(Dusk.text(15))
                .foregroundStyle(Dusk.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit {
                    Haptics.play(.select)
                    find.step(-1)
                    focused = true
                }
                .onKeyPress(.upArrow) {
                    Haptics.play(.select)
                    find.step(-1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    Haptics.play(.select)
                    find.step(1)
                    return .handled
                }
                .accessibilityLabel(uiString("find_in_chat", table: .search))
            Text(counter)
                .font(Dusk.text(13))
                .monospacedDigit()
                .contentTransition(.numericText())
                .motion(Motion.snappy, value: counter)
                .foregroundStyle(Dusk.muted)
                .lineLimit(1)
                .fixedSize()
            ActionButton("arrow_up", label: uiString("previous_match", table: .search), tint: Dusk.secondary, haptic: .select) { find.step(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(find.matches.isEmpty)
            ActionButton("arrow_down", label: uiString("next_match", table: .search), tint: Dusk.secondary, haptic: .select) { find.step(1) }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(find.matches.isEmpty)
            ActionButton("x", label: uiString("close_find", table: .search), tint: Dusk.muted) { find.close() }
                .keyboardShortcut(.cancelAction)
        }
        .frame(minHeight: 48)
        .background(Dusk.panel)
        // A query that stops matching anything warns once.
        .haptic(trigger: !find.query.isBlank && find.matches.isEmpty) { _, none in none ? .warning : nil }
        .onChange(of: find.query) { find.update(messages, queryChanged: true) }
        .onChange(of: messages.count) { find.update(messages, queryChanged: false) }
        .onChange(of: find.focus, initial: true) { focused = true }
    }

    private var counter: String {
        guard !find.query.isBlank else { return "" }
        guard !find.matches.isEmpty else { return uiString("no_matches", table: .search) }
        return uiString("match_of", table: .search, find.index + 1, find.matches.count)
    }
}

/// The tint of a message that holds the query; the current match is stronger.
struct FindTint: View {
    let id: Int64

    @Environment(FindState.self) private var find: FindState?

    var body: some View {
        if let find, find.matched.contains(id) {
            RoundedRectangle.rounded(.medium)
                .strokeBorder(Dusk.amber.opacity(find.current == id ? 0.9 : 0.35), lineWidth: find.current == id ? 2 : 1)
                .padding(.horizontal, -8)
                .allowsHitTesting(false)
        }
    }
}
