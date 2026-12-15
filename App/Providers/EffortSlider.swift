// The reasoning effort as a slider with a stop per level, as in the original: Default
// (the parameter is not sent), Off, Minimal, Low, Medium, High, Extra high, Max.
import DuskCore
import SwiftUI
import UIKit

struct EffortSlider: View {
    /// One of `Settings.efforts`.
    let effort: String
    /// The model it applies to, shown under the level.
    let model: String
    /// Called once the finger lifts, with the level it stopped on.
    let commit: (String) -> Void

    @State private var position: Double?

    private let levels = Settings.efforts

    private var shown: String {
        position.map { levels[Int($0.rounded())] } ?? effort
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 2) {
                    Text(uiString("reasoning_effort", table: .settings))
                        .font(Dusk.text(12))
                        .foregroundStyle(Dusk.muted)
                    Text(effortTitle(shown))
                        .font(Dusk.text(18, .semibold))
                    Text(model)
                        .font(Dusk.mono(12))
                        .foregroundStyle(Dusk.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity)
                Button { choose(Settings.defaultEffort) } label: {
                    Glyph("x", size: 14, color: Dusk.muted).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(effort == Settings.defaultEffort)
                .opacity(effort == Settings.defaultEffort ? 0.35 : 1)
                .accessibilityLabel(uiString("effort_reset", table: .settings))
            }
            Slider(value: Binding(get: { position ?? Double(index(effort)) }, set: { value in
                let stop = value.rounded()
                if Int(stop) != Int((position ?? Double(index(effort))).rounded()) {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                position = stop
            }), in: 0...Double(levels.count - 1), step: 1) { editing in
                guard !editing, let position else { return }
                self.position = nil
                choose(levels[Int(position.rounded())])
            }
            .tint(Dusk.amber)
            .accessibilityLabel(uiString("reasoning_effort", table: .settings))
            .accessibilityValue(effortTitle(shown))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1 : -1
                let next = min(max(index(effort) + step, 0), levels.count - 1)
                choose(levels[next])
            }
            HStack {
                ForEach(levels, id: \.self) { level in
                    Circle().fill(index(level) <= index(shown) ? Dusk.amber : Dusk.raised).frame(width: 5, height: 5)
                    if level != levels.last { Spacer(minLength: 0) }
                }
            }
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    private func index(_ level: String) -> Int {
        levels.firstIndex(of: level) ?? 0
    }

    private func choose(_ level: String) {
        guard level != effort else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        commit(level)
    }
}
