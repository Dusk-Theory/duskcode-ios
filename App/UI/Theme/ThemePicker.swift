// The Appearance choice: the themes of `ThemeCatalog` with their swatches, "follow system",
// and a sample exchange drawn in the theme being worn. Hosted by the settings screen.
import DuskCore
import SwiftUI

struct ThemePicker: View {
    let s: Snapshot
    let vm: ChatViewModel

    var body: some View {
        let chosen = ThemeCatalog.find(s.settings.theme).id
        let follow = s.settings.themeMode != "fixed"
        sample
        VStack(spacing: 0) {
            ForEach(ThemeCatalog.all) { theme in
                row(theme, selected: theme.id == chosen)
            }
        }
        SheetToggle(title: uiString("follow_system", table: .settings),
                    enabled: Binding(get: { follow }, set: { choose(chosen, follow: $0) }))
        Hint(uiString("follow_system_hint", table: .settings))
    }

    private func choose(_ id: String, follow: Bool) {
        if id != ThemeCatalog.find(s.settings.theme).id { Haptics.play(.select) }
        vm.execute(.theme(id: id, mode: follow ? "system" : "fixed"))
    }

    private func row(_ theme: DuskCore.Theme, selected: Bool) -> some View {
        Button {
            choose(theme.id, follow: s.settings.themeMode != "fixed")
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: -6) {
                    ForEach(Array(theme.swatches.enumerated()), id: \.offset) { _, rgb in
                        Circle()
                            .fill(Color(rgb))
                            .overlay(Circle().strokeBorder(Dusk.ink.opacity(0.25), lineWidth: 1))
                            .frame(width: 22, height: 22)
                    }
                }
                Text(theme.name)
                    .font(Dusk.text(16))
                    .foregroundStyle(selected ? Dusk.amber : Dusk.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if selected { Glyph("check", size: 19, color: Dusk.amber) }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .background(selected ? Dusk.amber.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A question and an answer with a label and code, in the worn theme.
    private var sample: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(uiString("sample_question", table: .settings))
                .font(Dusk.text(15))
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(Dusk.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity, alignment: .trailing)
            HStack(spacing: 6) {
                Text(uiString("sample_answer", table: .settings)).font(Dusk.text(15))
                MarkLabel(tone: .success, text: "Passed")
            }
            Text(highlightedSample)
                .font(Dusk.mono(13))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Dusk.panel, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(12)
        .background(Dusk.sky, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Dusk.line, lineWidth: 1))
        .padding(.bottom, 8)
        .accessibilityHidden(true)
    }

    private var highlightedSample: AttributedString {
        highlight("let answer = 42 // ok", language: "swift")
    }
}
