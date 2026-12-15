// How full the context is, as the original's message box shows it: a ring of four equal
// quarters filled as the context fills (`ContextMeter`), the share in its middle, coloured
// by how full it is. Nearly full it breathes, unless Reduce Motion is on. Opens the context.
import DuskCore
import SwiftUI

struct ContextRing: View {
    let meter: ContextMeter
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var breath = false

    var body: some View {
        Button {
            Haptics.play(.tap)
            open()
        } label: {
            ZStack {
                Quarters(fills: meter.quarters, color: color)
                    .opacity(meter.nearlyFull && !still && breath ? 0.5 : 1)
                    .animation(meter.nearlyFull && !still ? .easeInOut(duration: 1.3).repeatForever() : .default, value: breath)
                Text(meter.label)
                    .font(Dusk.text(meter.label.count > 2 ? 8 : 10, .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .motion(Motion.snappy, value: meter.label)
                    .foregroundStyle(Dusk.muted)
            }
            .frame(width: 30, height: 30)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.pressable(.icon))
        .duskHover()
        .onAppear { breath = true }
        .accessibilityLabel(uiString("context", table: .common))
        .accessibilityValue(meter.limit == 0 ? "—" : uiString("context_value", table: .composer, meter.label,
                                                               shortCount(meter.used), shortCount(meter.limit)))
        .accessibilityIdentifier("contextRing")
    }

    private var color: Color {
        switch meter.level {
        case .normal: Dusk.amber
        case .warning: Dusk.warning
        case .danger: Dusk.red
        }
    }
}

/// Four arcs with a gap between them: the track, and each quarter filled as far as it is.
private struct Quarters: View {
    let fills: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 2
            // Wide gaps (about 30° with the round caps) keep the four quarters apart at 30 pt.
            let gap = 0.62
            let quarter = Double.pi / 2
            let stroke = StrokeStyle(lineWidth: 3, lineCap: .round)
            for part in 0..<4 {
                let from = Double(part) * quarter + gap / 2 - Double.pi / 2
                let to = from + quarter - gap
                var track = Path()
                track.addArc(center: center, radius: radius, startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
                context.stroke(track, with: .color(Dusk.muted.opacity(0.22)), style: stroke)
                let covered = part < fills.count ? fills[part] : 0
                guard covered > 0 else { continue }
                var fill = Path()
                fill.addArc(center: center, radius: radius, startAngle: .radians(from),
                            endAngle: .radians(from + (to - from) * covered), clockwise: false)
                context.stroke(fill, with: .color(color), style: stroke)
            }
        }
        .accessibilityHidden(true)
    }
}
