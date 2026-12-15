// Search the chat,
// filter by questions or pinned, tap a row to jump to that message.
import DuskCore
import SwiftUI

struct MessageIndex: View {
    let s: Snapshot
    /// Called with the index of the chosen message in `s.messages`.
    let jump: (Int) -> Void

    @State private var filter = 0
    @State private var query = ""

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = s.messages.filter(\.pinned).count
        let matches = s.messages.indices.reversed().filter { index in
            let message = s.messages[index]
            return (filter == 0 || filter == 1 && message.role == "user" || filter == 2 && message.pinned)
                && (needle.isEmpty || message.content.range(of: needle, options: .caseInsensitive) != nil)
        }
        SheetField(label: uiString("find_messages", table: .chat), value: $query)
        HStack(spacing: 6) {
            ForEach(Array([uiString("all_messages", table: .chat), uiString("prompts_only", table: .chat), uiString("pinned_count", table: .chat, pins)].enumerated()),
                    id: \.offset) { index, label in
                let selected = filter == index
                Button { filter = index } label: {
                    Text(label)
                        .font(Dusk.text(14, .medium))
                        .foregroundStyle(selected ? Dusk.amber : Dusk.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(selected ? Dusk.amber.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? .clear : Dusk.muted.opacity(0.5), lineWidth: 1))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        if matches.isEmpty { Hint(uiString("no_messages", table: .chat)) }
        LazyVStack(spacing: 0) {
            ForEach(matches, id: \.self) { index in
                let message = s.messages[index]
                let excerpt = Self.excerpt(message.content, around: needle)
                SheetOption(icon: message.pinned ? "pin" : nil, title: excerpt,
                            color: message.pinned ? Dusk.amber : Dusk.ink,
                            hint: (message.role == "user" ? uiString("you", table: .chat) : "Duskcode") + " · #\(index + 1)") {
                    jump(index)
                }
            }
        }
        .accessibilityIdentifier("messageIndex")
    }

    /// Up to 150 characters starting a little before the first match, on one line.
    private static func excerpt(_ content: String, around needle: String) -> String {
        var start = 0
        if !needle.isEmpty, let found = content.range(of: needle, options: .caseInsensitive) {
            start = max(content.distance(from: content.startIndex, to: found.lowerBound) - 32, 0)
        }
        let text = content.dropFirst(start).prefix(150).map { $0.isNewline ? " " : $0 }
        return (start > 0 ? "…" : "") + String(text)
    }
}
