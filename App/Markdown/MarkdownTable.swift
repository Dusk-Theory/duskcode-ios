import DuskCore
import SwiftUI

/// A table that scrolls sideways; columns are sized by their longest cell.
struct MarkdownTable: View, Equatable {
    let rows: [[[MarkdownRun]]]

    @Environment(\.zoom) private var zoom

    nonisolated static func == (a: MarkdownTable, b: MarkdownTable) -> Bool { a.rows == b.rows }

    var body: some View {
        let widths = (0..<(rows.map(\.count).max() ?? 0)).map { column -> CGFloat in
            let characters = rows.map { row in
                column < row.count ? row[column].reduce(0) { $0 + $1.text.count } : 0
            }.max() ?? 0
            return CGFloat(min(26, max(7, characters)) * 8) * zoom + 28
        }
        let total = widths.reduce(0, +)
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { column, runs in
                            Text(styled(runs))
                                .font(Dusk.text(14 * zoom, index == 0 ? .semibold : .regular))
                                .lineSpacing(Dusk.lineGap(14, 20) * zoom)
                                .tint(Dusk.iris)
                                .textSelection(.enabled)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(width: widths[column], alignment: .leading)
                        }
                    }
                    .frame(width: total, alignment: .leading)
                    .background(index == 0 ? Dusk.raised : index % 2 == 0 ? Dusk.surface : Dusk.panel)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(Dusk.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
