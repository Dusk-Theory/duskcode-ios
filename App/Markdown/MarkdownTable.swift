import DuskCore
import SwiftUI

/// A table that scrolls sideways; columns are sized by their longest cell and aligned as the
/// separator row says, with a rule under the header.
struct MarkdownTable: View, Equatable {
    let rows: [[[MarkdownRun]]]
    var alignments: [String] = []
    var theme = ""

    @Environment(\.zoom) private var zoom

    nonisolated static func == (a: MarkdownTable, b: MarkdownTable) -> Bool {
        a.rows == b.rows && a.alignments == b.alignments && a.theme == b.theme
    }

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
                            let alignment = self.alignment(column)
                            Text(styled(runs))
                                .font(Dusk.text(14 * zoom, index == 0 ? .semibold : .regular))
                                .lineSpacing(Dusk.lineGap(14, 20) * zoom)
                                .multilineTextAlignment(alignment.text)
                                .tint(Dusk.iris)
                                .textSelection(.enabled)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(width: widths[column], alignment: alignment.frame)
                        }
                    }
                    .frame(width: total, alignment: .leading)
                    .background(index == 0 ? Dusk.raised : index % 2 == 0 ? Dusk.surface : Dusk.panel)
                    if index == 0 { Dusk.ink.opacity(0.22).frame(width: total, height: 1) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(Dusk.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Dusk.line, lineWidth: 1))
    }

    private func alignment(_ column: Int) -> (text: TextAlignment, frame: Alignment) {
        switch column < alignments.count ? alignments[column] : "" {
        case "center": (.center, .center)
        case "right": (.trailing, .trailing)
        default: (.leading, .leading)
        }
    }
}
