// The row under a message with copy, pin, fork and, for a question, "add to draft".
import DuskCore
import SwiftUI

struct MessageActions: View {
    let message: Message
    let s: Snapshot
    let vm: ChatViewModel

    @State private var fork = false

    var body: some View {
        let user = message.role == "user"
        HStack(spacing: 0) {
            if user { Spacer(minLength: 0) }
            CopyButton(text: message.content, label: uiString(user ? "copy_message" : "copy_response"))
            ActionButton("pin", label: uiString(message.pinned ? "unpin" : "pin"),
                         tint: message.pinned ? Dusk.amber : Dusk.muted) {
                vm.execute(.pin(chat: s.active, id: message.id, pinned: !message.pinned))
            }
            ActionButton("fork", label: uiString("fork"), tint: Dusk.muted) { fork = true }
            if user {
                ActionButton("pencil", label: uiString("reuse"), tint: Dusk.muted) {
                    vm.edit([vm.draft, message.content]
                        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        .joined(separator: "\n"))
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.bottom, 6)
        .alert(uiString("fork"), isPresented: $fork) {
            Button(uiString("cancel"), role: .cancel) {}
            Button(uiString("create_branch")) {
                vm.execute(.fork(chat: s.active, id: message.id, title: uiString("branch", String(s.title.prefix(60)))))
            }
        } message: {
            Text(uiString("fork_hint"))
        }
    }
}
