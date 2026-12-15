// Draws `[MarkdownBlock]`: text, lists, quotes and rules; tables and code cards (collapse,
// wrap, copy and run) have their own files.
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
/// previous frame while `streaming`, and caches finished messages.
struct ResponseText: View {
    let raw: String
    let s: Snapshot
    let vm: ChatViewModel
    var streaming = false

    @Environment(\.zoom) private var zoom
    @State private var stream = MarkdownStream()

    var body: some View {
        let blocks = stream.blocks ?? MarkdownCache.shared.blocks(raw) ?? []
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty {
                Text(raw)
                    .font(Dusk.text(16 * zoom))
                    .lineSpacing(Dusk.lineGap(16, 23) * zoom)
                    .textSelection(.enabled)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                row(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("markdown")
        .task(id: raw) { stream.submit(raw, vm: vm, streaming: streaming) }
    }

    private func row(_ block: MarkdownBlock) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if !block.marker.isEmpty {
                Text(block.marker)
                    .font(Dusk.text(16 * zoom, .medium))
                    .lineSpacing(Dusk.lineGap(16, 23) * zoom)
                    .foregroundStyle(block.marker == "☑" ? Dusk.mint : Dusk.iris)
                    .padding(.trailing, 8)
            }
            switch block.kind {
            case "rule":
                Dusk.line.frame(height: 1).padding(.vertical, 4)
            case "code":
                CodeCard(block: block, settings: s.settings, console: vm.console, streaming: streaming,
                         project: s.project)
                    .equatable()
            case "table":
                MarkdownTable(rows: block.rows).equatable()
            default:
                Paragraph(block: block).equatable()
            }
        }
        .padding(.leading, block.quote ? 12 : 0)
        .overlay(alignment: .leading) {
            if block.quote { Dusk.iris.frame(width: 4) }
        }
        .padding(.leading, CGFloat(block.indent) * 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Paragraph: View, Equatable {
    let block: MarkdownBlock

    @Environment(\.zoom) private var zoom

    nonisolated static func == (a: Paragraph, b: Paragraph) -> Bool { a.block == b.block }

    var body: some View {
        let size: CGFloat = switch block.level {
        case 1: 24
        case 2: 21
        case 3: 19
        default: 16
        }
        Text(styled(block.runs))
            .font(Dusk.text(size * zoom, block.level > 0 ? .bold : .regular))
            .lineSpacing(Dusk.lineGap(size, size + 7) * zoom)
            .foregroundStyle(block.quote ? Dusk.secondary : Dusk.ink)
            .tint(Dusk.iris)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Inline runs as one attributed string (bold, italic, strike, code, links).
func styled(_ runs: [MarkdownRun]) -> AttributedString {
    var result = AttributedString()
    for run in runs {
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
