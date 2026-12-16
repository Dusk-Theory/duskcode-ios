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
/// The fill is the track's own stroke cut at an angle, so its visible length, round caps
/// included, is the quarter's share of the visible track.
private struct Quarters: View {
    let fills: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 2
            let width = 3.0
            // Wide gaps (about 30° with the round caps) keep the four quarters apart at 30 pt.
            let gap = 0.62
            let quarter = Double.pi / 2
            // The angle a round cap reaches past the arc's end.
            let cap = width / 2 / radius
            let stroke = StrokeStyle(lineWidth: width, lineCap: .round)
            for part in 0..<4 {
                let from = Double(part) * quarter + gap / 2 - Double.pi / 2
                let to = from + quarter - gap
                var track = Path()
                track.addArc(center: center, radius: radius, startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
                context.stroke(track, with: .color(Dusk.muted.opacity(0.22)), style: stroke)
                let covered = part < fills.count ? min(1, fills[part]) : 0
                guard covered > 0 else { continue }
                let start = from - cap
                let end = start + (to - from + 2 * cap) * covered
                var wedge = Path()
                wedge.move(to: center)
                // Back past the start cap's full curve, which is always part of the fill.
                wedge.addArc(center: center, radius: radius + width, startAngle: .radians(start - cap),
                             endAngle: .radians(end), clockwise: false)
                wedge.closeSubpath()
                context.drawLayer { layer in
                    layer.clip(to: wedge)
                    layer.stroke(track, with: .color(color), style: stroke)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
