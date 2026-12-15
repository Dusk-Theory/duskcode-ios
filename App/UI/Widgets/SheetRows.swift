// Rows, hints and choices the sheets and panels are built from.
import SwiftUI

/// A small muted heading inside a sheet.
struct SheetSection: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Dusk.text(13, .medium))
            .foregroundStyle(Dusk.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 14, leading: 8, bottom: 8, trailing: 0))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A tappable row with an optional icon, a hint line and a check mark when selected.
struct SheetOption: View {
    var icon: String?
    let title: String
    var color: Color = Dusk.ink
    var selected = false
    var hint: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button {
            Haptics.play(.select)
            action()
        } label: {
            HStack(spacing: 12) {
                if let icon { Glyph(icon, size: 21, color: selected ? Dusk.amber : color) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Dusk.text(16)).foregroundStyle(selected ? Dusk.amber : color).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let hint {
                        Text(hint).font(Dusk.text(13)).foregroundStyle(Dusk.muted).multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected { Glyph("check", size: 19, color: Dusk.amber) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(selected ? Dusk.amber.opacity(0.12) : hovered ? Dusk.ink.opacity(0.05) : .clear,
                        in: .rounded(.medium))
            .contentShape(.rounded(.medium))
            .motion(Motion.snappy, value: selected)
        }
        .buttonStyle(.pressable(.row))
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Muted explanatory text.
struct Hint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Dusk.text(13))
            .lineSpacing(3)
            .foregroundStyle(Dusk.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
    }
}

/// A row with a title and a switch.
struct SheetToggle: View {
    let title: String
    @Binding var enabled: Bool

    var body: some View {
        Toggle(title, isOn: $enabled)
            .font(Dusk.text(15))
            .tint(Dusk.amber)
            .padding(6)
            .frame(minHeight: 44)
    }
}

/// A thin separator in the palette's line colour.
struct SheetRule: View {
    var body: some View {
        Rectangle().fill(Dusk.line).frame(height: 1).frame(maxWidth: .infinity)
    }
}

/// One choice out of a few, side by side. `current` may be -1 for none. The selection's
/// pill slides to the new choice.
struct SheetSegment: View {
    let labels: [String]
    let current: Int
    let choose: (Int) -> Void

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                let selected = index == current
                Button {
                    if index != current { Haptics.play(.select) }
                    choose(index)
                } label: {
                    Text(label)
                        .font(Dusk.text(14))
                        .foregroundStyle(selected ? Dusk.amber : Dusk.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if selected {
                                RoundedRectangle.rounded(.small).fill(Dusk.raised)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(.rounded(.small))
                }
                .buttonStyle(.pressable())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Dusk.panel, in: .rounded(.medium))
        .motion(Motion.snappy, value: current)
    }
}
