// What can be done with a message: the long-press menu on every message (Copy, Select,
// Pin, Fork, Reuse, Quote) and the row of actions kept under the newest answer only.
import DuskCore
import SwiftUI

/// The row under the newest answer: copy, pin, fork, quote.
struct MessageActions: View {
    let message: Message
    let s: Snapshot
    let vm: ChatViewModel

    @State private var fork = false

    var body: some View {
        HStack(spacing: 0) {
            CopyButton(text: Marks.unmarked(message.content), label: uiString("copy_response", table: .chat))
            ActionButton("pin", label: uiString(message.pinned ? "unpin" : "pin", table: .chat),
                         tint: message.pinned ? Dusk.amber : Dusk.muted, haptic: .toggle(on: !message.pinned)) {
                vm.execute(.pin(chat: s.active, id: message.id, pinned: !message.pinned))
            }
            ActionButton("fork", label: uiString("fork", table: .chat), tint: Dusk.muted) { fork = true }
            Button {
                Haptics.play(.tap)
                vm.quote(message.content)
            } label: {
                Glyph(symbol: "arrowshape.turn.up.left", size: 19, color: Dusk.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(uiString("quote", table: .chat))
            Spacer(minLength: 0)
        }
        .padding(.bottom, 10)
        .forkAlert($fork, message: message, s: s, vm: vm)
    }
}

extension View {
    /// The long-press menu of a message, with a short preview instead of the whole message.
    func messageMenu(_ message: Message, s: Snapshot, vm: ChatViewModel) -> some View {
        modifier(MessageMenu(message: message, s: s, vm: vm))
    }

    fileprivate func forkAlert(_ shown: Binding<Bool>, message: Message, s: Snapshot, vm: ChatViewModel) -> some View {
        alert(uiString("fork", table: .chat), isPresented: shown) {
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("create_branch", table: .chat)) {
                Haptics.play(.success)
                vm.execute(.fork(chat: s.active, id: message.id, title: uiString("branch", table: .chat, String(s.title.prefix(60)))))
            }
        } message: {
            Text(uiString("fork_hint", table: .chat))
        }
    }
}

private struct MessageMenu: ViewModifier {
    let message: Message
    let s: Snapshot
    let vm: ChatViewModel

    @State private var fork = false
    @State private var select = false

    func body(content: Content) -> some View {
        let user = message.role == "user"
        let text = Marks.unmarked(message.content)
        content
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14))
            .contextMenu {
                Button {
                    Haptics.play(.copy)
                    UIPasteboard.general.string = text
                } label: {
                    Label(uiString(user ? "copy_message" : "copy_response", table: .chat), systemImage: "doc.on.doc")
                }
                Button {
                    Haptics.play(.select)
                    select = true
                } label: {
                    Label(uiString("select_text", table: .chat), systemImage: "selection.pin.in.out")
                }
                Button {
                    Haptics.play(.tap)
                    vm.quote(message.content)
                } label: {
                    Label(uiString("quote", table: .chat), systemImage: "arrowshape.turn.up.left")
                }
                Button {
                    Haptics.play(.tap)
                    vm.edit([vm.draft, text].filter { !$0.isBlank }.joined(separator: "\n"))
                } label: {
                    Label(uiString("reuse", table: .chat), systemImage: "pencil")
                }
                Button {
                    Haptics.play(.toggle(on: !message.pinned))
                    vm.execute(.pin(chat: s.active, id: message.id, pinned: !message.pinned))
                } label: {
                    Label(uiString(message.pinned ? "unpin" : "pin", table: .chat), systemImage: message.pinned ? "pin.slash" : "pin")
                }
                Button {
                    Haptics.play(.select)
                    fork = true
                } label: {
                    Label(uiString("fork", table: .chat), systemImage: "arrow.triangle.branch")
                }
            } preview: {
                Text(String(text.prefix(280)) + (text.count > 280 ? "…" : ""))
                    .font(Dusk.text(15))
                    .foregroundStyle(Dusk.ink)
                    .padding(14)
                    .frame(width: 300, alignment: .leading)
                    .background(Dusk.surface)
            }
            .forkAlert($fork, message: message, s: s, vm: vm)
            .sheet(isPresented: $select) { SelectText(text: text) }
    }
}

extension ChatViewModel {
    /// Put `text` in the draft as a Markdown quote, after what is already typed. Long text is
    /// cut, so the quote points at the message rather than repeating it.
    func quote(_ text: String) {
        let plain = Marks.unmarked(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = plain.count > 600 ? String(plain.prefix(600)) + "…" : plain
        let quoted = cut.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
        edit([draft.trimmingCharacters(in: .newlines), quoted].filter { !$0.isBlank }.joined(separator: "\n\n") + "\n\n")
    }
}
