// A word with a light passing through its letters (the original's `activity::shimmer`):
// each letter is the muted colour lit toward the text's by how near the light is. Only
// colours change, so the word keeps its width and nothing beside it moves. Still under
// Reduce Motion, where no letter is lit.
import SwiftUI

enum ShimmerLight {
    /// One pass and the rest after it, in seconds.
    static let cycle = 2.3
    /// The share of the cycle the light travels in.
    static let travel = 0.61
    /// How wide the light is, in letters.
    static let width = 2.2

    /// How near the light is to each of `count` letters at `phase` (0 to 1 of the cycle),
    /// from 0 to 1. At the start and the end of the cycle no letter is lit.
    static func near(count: Int, phase: Double) -> [Double] {
        let travelled = min(phase / travel, 1)
        // Eased at both ends, from before the first letter to past the last.
        let eased = 0.5 - 0.5 * cos(Double.pi * travelled)
        let at = -3 * width + (Double(count) + 6 * width) * eased
        return (0..<count).map { index in
            let far = (Double(index) - at) / width
            return exp(-far * far)
        }
    }
}

struct ShimmerText: View {
    let text: String
    var base = Dusk.secondary
    var bright = Dusk.ink

    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Text(text)
            .foregroundStyle(base)
            .overlay(alignment: .leading) {
                if !still {
                    TimelineView(.animation) { context in
                        lit(phase: context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: ShimmerLight.cycle) / ShimmerLight.cycle)
                    }
                }
            }
            .accessibilityLabel(text)
    }

    /// The same letters in the bright colour, each as strong as the light is near.
    private func lit(phase: Double) -> Text {
        var lit = AttributedString(text)
        let near = ShimmerLight.near(count: lit.characters.count, phase: phase)
        var at = lit.startIndex
        for strength in near {
            let next = lit.characters.index(after: at)
            lit[at..<next].foregroundColor = bright.opacity(strength)
            at = next
        }
        return Text(lit)
    }
}
