// The files one step changed, each with its diff.
import DuskCore
import SwiftUI

/// File list of one step; a file expands to its unified diff.
struct ChangesPanel: View {
    let changes: Changes

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(changes.files.enumerated()), id: \.offset) { _, file in
                FilePatch(file: file)
            }
            if changes.partial { Hint(uiString("diff_partial", table: .activity)) }
        }
    }
}

private struct FilePatch: View {
    let file: FileDiff
    @Environment(\.zoom) private var zoom
    @State private var expanded = false
    @State private var full = false

    var body: some View {
        let kind = file.kind == "added" ? "file_added" : file.kind == "deleted" ? "file_deleted" : "file_modified"
        Button {
            Haptics.play(.tap)
            withMotion(Motion.smooth) { expanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Glyph(expanded ? "caret_down" : "caret_right", size: 14, color: Dusk.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(file.path)
                        .font(Dusk.mono(13 * zoom))
                        .foregroundStyle(Dusk.ink)
                        .lineLimit(expanded ? 6 : 1)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                    Text(uiString(kind, table: .activity)).font(Dusk.text(12 * zoom)).foregroundStyle(Dusk.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("+\(file.added)").font(Dusk.text(13 * zoom)).foregroundStyle(Dusk.mint)
                Text("−\(file.removed)").font(Dusk.text(13 * zoom)).foregroundStyle(Dusk.red)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(.row))
        .onChange(of: file.patch) { full = false }
        if expanded {
            let lines = Self.lines(file.patch)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(uiString("diff", table: .activity)).font(Dusk.text(14)).foregroundStyle(Dusk.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    CopyButton(text: file.patch, label: uiString("copy_diff", table: .activity))
                }
                .padding(.leading, 10)
                BoundedScroll(maxHeight: 340) {
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array((full ? lines : Array(lines.prefix(14))).enumerated()), id: \.offset) { _, line in
                                let color = Self.color(line)
                                Text(line.isEmpty ? " " : line)
                                    .font(Dusk.mono(13 * zoom))
                                    .foregroundStyle(color)
                                    .lineSpacing(3)
                                    .fixedSize()
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(color.opacity(0.07))
                            }
                        }
                    }
                }
                if lines.count > 14 {
                    SheetLink(uiString(full ? "fold_diff" : "show_all", table: .activity)) { full.toggle() }
                }
                if file.truncated { Hint(uiString("diff_truncated", table: .activity)) }
            }
            .background(Dusk.panel)
            .clipShape(.rounded(.small))
            .padding(.bottom, 6)
        }
    }

    private static func lines(_ patch: String) -> [String] {
        var text = Substring(patch)
        while text.last == "\n" { text.removeLast() }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private static func color(_ line: String) -> Color {
        switch line.first {
        case "+": Dusk.mint
        case "-": Dusk.red
        case "@": Dusk.iris
        default: Dusk.secondary
        }
    }
}
