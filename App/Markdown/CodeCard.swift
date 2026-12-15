import DuskCore
import SwiftUI

private let shells: Set<String> = ["sh", "bash", "shell", "zsh", "console", "fish"]

/// A code block with collapse, wrap and copy; a shell block can also run after a question.
struct CodeCard: View, Equatable {
    let block: MarkdownBlock
    let settings: Settings
    let console: Console
    let streaming: Bool
    let project: Project?
    /// The worn theme's id: the colours of the code change with it.
    var theme = ""

    @Environment(\.zoom) private var zoom
    /// nil follows the "wrap code" setting.
    @State private var wrapped: Bool?
    @State private var open = true
    @State private var confirm = false
    @State private var result: String?
    @State private var running = false

    nonisolated static func == (a: CodeCard, b: CodeCard) -> Bool {
        a.block == b.block && a.streaming == b.streaming && a.project == b.project && a.theme == b.theme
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
        let shape = RoundedRectangle.rounded(.large)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    Haptics.play(.tap)
                    withMotion(Motion.smooth) { open.toggle() }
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
                .buttonStyle(.pressable(.row))
                if !streaming, shells.contains(language.lowercased()),
                   !code.isBlank, code.count <= Limits.command {
                    ActionButton("play", label: uiString("run_block", table: .chat), tint: console.busy ? Dusk.muted : Dusk.mint) {
                        confirm = true
                    }
                    .disabled(console.busy)
                }
                ActionButton("wrap", label: uiString("wrap", table: .settings), tint: wrap ? Dusk.amber : Dusk.muted,
                             haptic: .toggle(on: !wrap)) { wrapped = !wrap }
                CopyButton(text: code, label: uiString("copy_code", table: .chat))
            }
            .padding(.leading, 8)
            .background(Dusk.surface)
            if open {
                let text = Text(MarkdownCache.shared.highlighted(code, language: block.language))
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
                Button(termux ? uiString("stop_waiting", table: .terminal) : uiString("stop", table: .common)) {
                    Haptics.play(.stop)
                    console.cancel()
                }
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
            Button(uiString("run", table: .common)) {
                Haptics.play(.success)
                run(code)
            }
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
