// Message history: search the chat, filter by prompts (the default, D15), all or pinned,
// see where the transcript is, and tap a row to jump to that message by its id.
import DuskCore
import SwiftUI

struct MessageIndex: View {
    let s: Snapshot
    /// Called with the id of the chosen message.
    let jump: (Int64) -> Void

    @State private var filter = Filter.prompts
    @State private var query = ""

    private enum Filter: Int, CaseIterable {
        case prompts, all, pinned
    }

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = s.messages.filter(\.pinned).count
        let matches = s.messages.indices.reversed().filter { index in
            let message = s.messages[index]
            let kept = switch filter {
            case .prompts: message.role == "user"
            case .all: true
            case .pinned: message.pinned
            }
            return kept && (needle.isEmpty || TextFold.contains(message.content, needle))
        }
        let here = hereIndex(matches)
        SheetField(label: uiString("find_messages", table: .chat), value: $query)
        HStack(spacing: 6) {
            ForEach(Filter.allCases, id: \.self) { option in
                chip(option, pins: pins)
            }
            Spacer(minLength: 0)
        }
        if matches.isEmpty { Hint(uiString("no_messages", table: .chat)) }
        LazyVStack(spacing: 0) {
            ForEach(matches, id: \.self) { index in
                let message = s.messages[index]
                let excerpt = Self.excerpt(Marks.unmarked(message.content), around: needle)
                let who = message.role == "user" ? uiString("you", table: .chat) : "Duskcode"
                let marker = index == here ? " · " + uiString("you_are_here", table: .chat) : ""
                SheetOption(icon: message.pinned ? "pin" : nil, title: excerpt,
                            color: message.pinned ? Dusk.amber : Dusk.ink, selected: index == here,
                            hint: who + " · #\(index + 1)" + marker) {
                    jump(message.id)
                }
            }
        }
        .accessibilityIdentifier("messageIndex")
    }

    private func chip(_ option: Filter, pins: Int) -> some View {
        let selected = filter == option
        let label = switch option {
        case .prompts: uiString("prompts_only", table: .chat)
        case .all: uiString("all_messages", table: .chat)
        case .pinned: uiString("pinned_count", table: .chat, pins)
        }
        return Button {
            if filter != option { Haptics.play(.select) }
            filter = option
        } label: {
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

    /// The listed message at or before the one the transcript shows now.
    private func hereIndex(_ matches: [Int]) -> Int? {
        guard let visible = ChatNavigation.shared.visible,
              let shown = s.messages.firstIndex(where: { $0.id == visible }) else { return nil }
        return matches.first { $0 <= shown }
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

/// The message history as its own sheet, opened by the composer's history button.
struct HistorySheet: View {
    let s: Snapshot

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(uiString("message_history", table: .chat))
                        .font(Dusk.text(22, .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Button { dismiss() } label: {
                        Glyph("x", size: 18, color: Dusk.muted).frame(width: 44, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(uiString("close", table: .common))
                }
                .padding(.leading, 6)
                .padding(.bottom, 12)
                MessageIndex(s: s) { id in
                    dismiss()
                    ChatNavigation.shared.jump(to: id)
                }
            }
            .padding(EdgeInsets(top: 24, leading: 18, bottom: 24, trailing: 18))
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Dusk.surface)
        .preferredColorScheme(ThemeStore.shared.scheme)
    }
}
