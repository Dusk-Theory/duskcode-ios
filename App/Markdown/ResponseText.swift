// Draws `[MarkdownBlock]`: text, lists, quotes and rules; tables and code cards (collapse,
// wrap, copy and run) have their own files, image cards (`RemoteImageCard`) live in Connectors/.
import DuskCore
import SwiftUI

/// Parses the newest text off the main actor. While a parse runs, newer texts replace each
/// other, so a fast stream shows every frame it can and never falls behind.
@MainActor @Observable
private final class MarkdownStream {
    private(set) var blocks: [MarkdownBlock]?
    @ObservationIgnored private var pending: String?
    @ObservationIgnored private var running = false

    func submit(_ text: String, vm: ChatViewModel, streaming: Bool) {
        pending = text
        guard !running else { return }
        running = true
        Task {
            while let source = pending {
                pending = nil
                if let hit = MarkdownCache.shared.blocks(source) {
                    // A finished answer found as the last stream frame moves to the lasting cache.
                    if !streaming { MarkdownCache.shared.keep(source, hit, streaming: false) }
                    blocks = hit
                    continue
                }
                let result = await Task.detached(priority: .userInitiated) { vm.markdown(source) }.value
                MarkdownCache.shared.keep(source, result, streaming: streaming)
                blocks = result
            }
            running = false
        }
    }
}

/// An answer rendered as Markdown. Parses off the main actor with `vm.markdown`, keeps the
/// previous frame while `streaming`, and caches finished messages. Links open only after a
/// confirmation that shows their host (`SafeLinks`).
struct ResponseText: View {
    let raw: String
    let s: Snapshot
    let vm: ChatViewModel
    var streaming = false

    @Environment(\.zoom) private var zoom
    @ScaledMetric(relativeTo: .body) private var typeScale: CGFloat = 1
    @State private var stream = MarkdownStream()

    var body: some View {
        let blocks = stream.blocks ?? MarkdownCache.shared.blocks(raw) ?? []
        // Read here so the Equatable rows below are rebuilt when the theme changes.
        let theme = ThemeStore.shared.theme.id
        VStack(alignment: .leading, spacing: 12) {
            if blocks.isEmpty {
                Text(Marks.unmarked(raw))
                    .font(Dusk.text(17 * zoom * typeScale))
                    .lineSpacing(Dusk.lineGap(17, 25) * zoom * typeScale)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                row(block, theme: theme)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .safeLinks()
        .accessibilityIdentifier("markdown")
        .task(id: raw) { stream.submit(raw, vm: vm, streaming: streaming) }
    }

    private func row(_ block: MarkdownBlock, theme: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if !block.marker.isEmpty {
                Text(block.marker)
                    .font(Dusk.text(17 * zoom * typeScale, .medium))
                    .lineSpacing(Dusk.lineGap(17, 25) * zoom * typeScale)
                    .foregroundStyle(block.marker == "☑" ? Dusk.mint : block.marker == "☐" ? Dusk.muted : Dusk.iris)
                    .padding(.trailing, 8)
            }
            switch block.kind {
            case "rule":
                Dusk.line.frame(height: 1).padding(.vertical, 4)
            case "code":
                CodeCard(block: block, settings: s.settings, console: vm.console, streaming: streaming,
                         project: s.project, theme: theme)
                    .equatable()
            case "table":
                MarkdownTable(rows: block.rows, alignments: block.alignments, theme: theme).equatable()
            case "image":
                if let run = block.runs.first, let link = run.link, let url = URL(string: link) {
                    RemoteImageCard(url: url, alt: run.text, trusted: WebImages.trusted(link, in: s))
                }
            default:
                Paragraph(block: block, theme: theme).equatable()
            }
        }
        .padding(.leading, CGFloat(block.quoteDepth) * 12)
        .overlay(alignment: .leading) {
            if block.quoteDepth > 0 {
                HStack(spacing: 9) {
                    ForEach(0..<block.quoteDepth, id: \.self) { _ in
                        Dusk.iris.opacity(0.7).frame(width: 3)
                    }
                }
            }
        }
        .padding(.leading, CGFloat(block.indent) * 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Paragraph: View, Equatable {
    let block: MarkdownBlock
    let theme: String

    @Environment(\.zoom) private var zoom
    @ScaledMetric(relativeTo: .body) private var typeScale: CGFloat = 1

    nonisolated static func == (a: Paragraph, b: Paragraph) -> Bool { a.block == b.block && a.theme == b.theme }

    var body: some View {
        let (size, weight): (CGFloat, Font.Weight) = switch block.level {
        case 1: (25, .bold)
        case 2: (22, .semibold)
        case 3: (19, .semibold)
        case 4: (17, .semibold)
        case 5: (16, .semibold)
        case 6: (15, .semibold)
        default: (17, .regular)
        }
        Text(styled(block.runs))
            .font(Dusk.text(size * zoom * typeScale, weight))
            .lineSpacing(Dusk.lineGap(size, size + 8) * zoom * typeScale)
            .foregroundStyle(block.quote || block.level == 6 ? Dusk.secondary : Dusk.ink)
            .tint(Dusk.iris)
            .padding(.top, block.level > 0 && block.level <= 2 ? 4 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(block.level > 0 ? .isHeader : [])
    }
}

/// Inline runs as one attributed string (bold, italic, strike, code, links, colour labels).
func styled(_ runs: [MarkdownRun]) -> AttributedString {
    var result = AttributedString()
    for run in runs {
        if let tone = run.tone {
            result.append(markLabel(tone, run.text))
            continue
        }
        var piece = AttributedString(run.text)
        var intent: InlinePresentationIntent = []
        if run.bold { intent.insert(.stronglyEmphasized) }
        if run.italic { intent.insert(.emphasized) }
        if run.code { intent.insert(.code) }
        if !intent.isEmpty { piece.inlinePresentationIntent = intent }
        let line: Text.LineStyle = .single
        if run.strike { piece.strikethroughStyle = line }
        if let link = run.link {
            if let url = URL(string: link) { piece.link = url }
            piece.underlineStyle = line
        }
        let color: Color? = run.code ? Dusk.amber : run.link != nil ? Dusk.iris : nil
        if let color { piece.foregroundColor = color }
        result.append(piece)
    }
    return result
}
