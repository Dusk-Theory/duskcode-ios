// The parts around the field: the + menu, the `/` and `@` suggestions over the card, the
// pastes held as chips, and the messages queued while a turn runs.
import DuskCore
import SwiftUI
import UIKit

/// What the + menu can add; `attachmentPickers` presents the picker for each.
enum AttachmentSource {
    case camera, photos, files
}

struct ComposerPlus: View {
    let attach: (AttachmentSource) -> Void
    let paste: () -> Void
    let examples: () -> Void

    var body: some View {
        Menu {
            Button { pick(.camera) } label: { Label(uiString("camera", table: .composer), systemImage: "camera") }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button { pick(.photos) } label: { Label(uiString("photos", table: .composer), systemImage: "photo.on.rectangle") }
            Button { pick(.files) } label: { Label(uiString("files", table: .composer), systemImage: "doc") }
            Button(action: paste) { Label(uiString("paste", table: .composer), systemImage: "doc.on.clipboard") }
            Divider()
            Button {
                Haptics.play(.select)
                examples()
            } label: { Label(uiString("examples", table: .composer), systemImage: "text.bubble") }
        } label: {
            Glyph("paperclip", size: 21, color: Dusk.secondary)
                .frame(width: 36, height: 36)
                .background(Dusk.raised.opacity(0.6), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(uiString("attach_menu", table: .composer))
        .accessibilityIdentifier("plusMenu")
    }

    private func pick(_ source: AttachmentSource) {
        Haptics.play(.select)
        attach(source)
    }
}

/// The commands or names the word being typed may go on to; a tap or Tab completes the first.
struct SuggestionMenu: View {
    let items: [Suggestion]
    let choose: (Suggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                Button { choose(item) } label: {
                    HStack(spacing: 10) {
                        Text(item.title)
                            .font(Dusk.mono(14, .medium))
                            .foregroundStyle(index == 0 ? Dusk.amber : Dusk.ink)
                        if let hint = item.hint {
                            Text(hint).font(Dusk.text(13)).foregroundStyle(Dusk.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(index == 0 ? Dusk.amber.opacity(0.10) : .clear, in: .rounded(.small))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(.row))
            }
        }
        .padding(4)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Dusk.raised, in: .rounded(.large))
        .overlay(RoundedRectangle.rounded(.large).strokeBorder(Dusk.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .accessibilityIdentifier("suggestions")
    }
}

/// One entry of the suggestion menu: a slash command or an `@` name.
struct Suggestion: Equatable {
    enum Kind: Equatable { case command, mention(Range<String.Index>) }

    let kind: Kind
    /// What is put in: "/model" or the name after the `@`.
    let value: String

    var title: String {
        if case .mention = kind { return "@" + value }
        return value
    }

    var hint: String? {
        guard kind == .command else { return nil }
        return switch value {
        case "/new": uiString("command_new", table: .composer)
        case "/model": uiString("command_model", table: .composer)
        case "/effort": uiString("command_effort", table: .composer)
        case "/context": uiString("command_context", table: .composer)
        case "/history": uiString("command_history", table: .composer)
        case "/settings": uiString("command_settings", table: .composer)
        case "/projects": uiString("command_projects", table: .composer)
        case "/rename": uiString("command_rename", table: .composer)
        case "/terminal": uiString("command_terminal", table: .composer)
        case "/changes": uiString("command_changes", table: .composer)
        default: nil
        }
    }
}

/// The long pastes kept aside, each removable.
struct PasteChips: View {
    let pastes: [String]
    let remove: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(pastes.enumerated()), id: \.offset) { index, paste in
                    HStack(spacing: 6) {
                        Glyph(symbol: "doc.plaintext", size: 14, color: Dusk.secondary)
                        Text(uiString("pasted_text", table: .composer, uiNumber(paste.count)))
                            .font(Dusk.text(13))
                            .foregroundStyle(Dusk.ink)
                            .lineLimit(1)
                        Button {
                            Haptics.play(.destructive)
                            remove(index)
                        } label: {
                            Glyph("x", size: 12, color: Dusk.muted).frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable(.icon))
                        .accessibilityLabel(uiString("remove", table: .composer))
                    }
                    .padding(.leading, 10)
                    .background(Dusk.raised, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
    }
}

/// Messages typed while the turn runs, in the order they go: each can be edited, sent now
/// (ending the turn) or removed.
struct OutboxList: View {
    let items: [Outbox.Item]
    let edit: (Int) -> Void
    let sendNow: (Int) -> Void
    let remove: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Glyph(symbol: "clock", size: 14, color: Dusk.muted)
                    Text(item.draft.text.replacingOccurrences(of: "\n", with: " "))
                        .font(Dusk.text(14))
                        .foregroundStyle(Dusk.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    attached(item)
                    Menu {
                        Button { edit(item.id) } label: { Label(uiString("edit_queued", table: .composer), systemImage: "pencil") }
                        Button { sendNow(item.id) } label: { Label(uiString("send_now", table: .composer), systemImage: "arrow.up") }
                        Button(role: .destructive) {
                            Haptics.play(.destructive)
                            remove(item.id)
                        } label: {
                            Label(uiString("remove", table: .composer), systemImage: "trash")
                        }
                    } label: {
                        Glyph(symbol: "ellipsis", size: 16, color: Dusk.muted).frame(width: 36, height: 32).contentShape(Rectangle())
                    }
                    .accessibilityLabel(uiString("queued_actions", table: .composer))
                }
                .padding(.leading, 12)
                .background(Dusk.surface.opacity(0.9), in: .rounded(.medium))
                .entrance(.rise)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .accessibilityIdentifier("outbox")
    }

    /// What a queued message carries beside its text, as the desktop's row says it.
    @ViewBuilder private func attached(_ item: Outbox.Item) -> some View {
        let count = item.attachments.count + item.draft.pastes.count
        if count > 0 {
            HStack(spacing: 2) {
                Glyph(symbol: "paperclip", size: 12, color: Dusk.muted)
                Text(verbatim: "+\(uiNumber(count))").font(Dusk.text(12)).foregroundStyle(Dusk.muted)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(uiString("queued_attached", table: .composer, uiNumber(count)))
        }
    }
}
