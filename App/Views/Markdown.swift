// Draws `[MarkdownBlock]` (text, lists, quotes,
// rules, tables, code cards with collapse, wrap, copy and run).
import DuskCore
import SwiftUI

/// Parsed answers and coloured code kept while scrolling, bounded in size. Stream partials
/// are not kept, except the newest one: the finished answer usually equals it.
@MainActor
final class MarkdownCache {
    static let shared = MarkdownCache()

    private final class Parsed {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    private final class Colored {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }

    private let parsed = NSCache<NSString, Parsed>()
    private let colored = NSCache<NSString, Colored>()
    private var live: (text: String, blocks: [MarkdownBlock])?

    private init() {
        parsed.totalCostLimit = 720_000
        colored.totalCostLimit = 360_000
    }

    func blocks(_ text: String) -> [MarkdownBlock]? {
        if let live, live.text == text { return live.blocks }
        return parsed.object(forKey: text as NSString)?.blocks
    }

    func keep(_ text: String, _ blocks: [MarkdownBlock], streaming: Bool) {
        if streaming {
            live = (text, blocks)
        } else {
            parsed.setObject(Parsed(blocks), forKey: text as NSString, cost: text.utf16.count + blocks.count * 32 + 1)
        }
    }

    func highlighted(_ code: String) -> AttributedString {
        if let hit = colored.object(forKey: code as NSString) { return hit.text }
        let text = highlight(code)
        colored.setObject(Colored(text), forKey: code as NSString, cost: code.utf16.count + 1)
        return text
    }
}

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

private struct MarkdownTable: View, Equatable {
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

private let shells: Set<String> = ["sh", "bash", "shell", "zsh", "console", "fish"]

private struct CodeCard: View, Equatable {
    let block: MarkdownBlock
    let settings: Settings
    let console: Console
    let streaming: Bool
    let project: Project?

    @Environment(\.zoom) private var zoom
    /// nil follows the "wrap code" setting.
    @State private var wrapped: Bool?
    @State private var open = true
    @State private var confirm = false
    @State private var result: String?
    @State private var running = false

    nonisolated static func == (a: CodeCard, b: CodeCard) -> Bool {
        a.block == b.block && a.streaming == b.streaming && a.project == b.project
            && a.settings.wrapCode == b.settings.wrapCode && a.settings.termux == b.settings.termux
            && a.settings.commandTimeout == b.settings.commandTimeout
    }

    private var termux: Bool { project?.termux ?? settings.termux }

    private var code: String {
        let text = block.runs.map(\.text).joined()
        return text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    var body: some View {
        let code = code
        let language = block.language.trimmingCharacters(in: .whitespaces).isEmpty ? "code" : block.language
        let wrap = wrapped ?? settings.wrapCode
        let shape = RoundedRectangle(cornerRadius: 14)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    open.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Glyph(open ? "caret_down" : "caret_right", size: 15, color: Dusk.muted)
                        Text(language)
                            .font(Dusk.mono(13 * zoom))
                            .foregroundStyle(Dusk.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !streaming, shells.contains(language.lowercased()),
                   !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, code.count <= 8192 {
                    ActionButton("play", label: uiString("run_block", table: .chat), tint: console.busy ? Dusk.muted : Dusk.mint) {
                        confirm = true
                    }
                    .disabled(console.busy)
                }
                ActionButton("wrap", label: uiString("wrap", table: .settings), tint: wrap ? Dusk.amber : Dusk.muted) { wrapped = !wrap }
                CopyButton(text: code, label: uiString("copy_code", table: .chat))
            }
            .padding(.leading, 8)
            .background(Dusk.surface)
            if open {
                let text = Text(MarkdownCache.shared.highlighted(code))
                    .font(Dusk.mono(14 * zoom))
                    .lineSpacing(Dusk.lineGap(14, 21) * zoom)
                    .textSelection(.enabled)
                    .padding(14)
                if wrap {
                    text.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal) { text }
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                }
            }
            if running, console.busy {
                ProgressView().progressViewStyle(.linear).tint(Dusk.amber)
                Button(termux ? uiString("stop_waiting", table: .terminal) : uiString("stop", table: .common)) { console.cancel() }
                    .font(Dusk.text(14, .medium))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
            }
            if let result {
                Dusk.line.frame(height: 1)
                ScrollView {
                    Text(result)
                        .font(Dusk.mono(13 * zoom))
                        .foregroundStyle(Dusk.mint)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Dusk.panel)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Dusk.line, lineWidth: 1))
        .alert(uiString("run_question", table: .terminal), isPresented: $confirm) {
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("run", table: .common)) { run(code) }
        } message: {
            Text([termux ? "a-Shell" : "iOS · sh", project?.path, "", code, "", uiString("review_command", table: .terminal)]
                .compactMap { $0 }.joined(separator: "\n"))
        }
    }

    private func run(_ code: String) {
        guard !console.busy else { return }
        running = true
        result = nil
        console.run(code, termux: termux, seconds: settings.commandTimeout, root: project?.path ?? "") { execution in
            running = false
            result = execution?.output
        }
    }
}
