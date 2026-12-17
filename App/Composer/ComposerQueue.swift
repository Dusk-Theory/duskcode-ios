// The messages written while a turn runs, handled as the original handles them (terminal
// `app/thread/queue.rs`, desktop `pages/chat/waiting/queue.rs`). What the box holds waits
// with its pastes and files; when the turn ends everything waiting goes as one message;
// Stop gives it back to an empty box; Send now stops the turn and sends at once; Edit takes a
// message back into the box, in front of what is typed there. The rules live in `Outbox`.
import DuskCore

@MainActor struct ComposerQueue {
    let vm: ChatViewModel
    let chat: Int64
    private var store: ComposerStore { .shared }

    /// Keep what the box holds for after the turn, and empty the box. False when it holds
    /// nothing to send.
    func hold(_ draft: Draft) -> Bool {
        let files = vm.attachments
        guard store.changeOutbox(chat, { $0.enqueue(draft, attachments: files) }) else { return false }
        vm.keepAside(files)
        vm.edit("")
        store.clear(chat)
        return true
    }

    /// The turn ended: everything waiting goes as one message.
    func release() {
        guard let message = store.changeOutbox(chat, { $0.release() }) else { return }
        send(message, now: false)
    }

    /// Stop: what waits comes back into the box when the box is empty; otherwise it goes
    /// when the turn has ended.
    func unqueueIntoBox() {
        guard boxIsEmpty, let all = store.changeOutbox(chat, { $0.drain() }) else { return }
        restore(all.draft, files: all.attachments)
    }

    func edit(_ id: Int) {
        guard let item = store.changeOutbox(chat, { $0.remove(id) }) else { return }
        restore(item.draft, files: item.attachments)
    }

    /// Up over the empty box: the newest message comes back to edit. False when none waits.
    func editLast() -> Bool {
        guard let item = store.changeOutbox(chat, { $0.popLast() }) else { return false }
        restore(item.draft, files: item.attachments)
        return true
    }

    func sendNow(_ id: Int) {
        guard let item = store.changeOutbox(chat, { $0.remove(id) }) else { return }
        send(Outbox.Outgoing(text: item.message, attachments: item.attachments), now: true)
    }

    /// Drop a message and the files stored for it.
    func remove(_ id: Int) {
        guard let item = store.changeOutbox(chat, { $0.remove(id) }) else { return }
        Task { [engine = vm.engine, chat] in
            for file in item.attachments { try? await engine.removeSource(chat: chat, file) }
        }
    }

    private var boxIsEmpty: Bool {
        Draft(text: vm.draft, pastes: store.pastes(chat)).isEmpty && vm.attachments.isEmpty
    }

    /// Into the box, in front of what is typed there, as the desktop client restores a draft.
    private func restore(_ draft: Draft, files: [Attachment]) {
        let merged = draft.followed(by: Draft(text: vm.draft, pastes: store.pastes(chat)))
        store.set(merged, chat: chat)
        vm.edit(merged.text)
        vm.putBack(files)
    }

    /// A message that cannot go comes back into its chat's box, or waits again when another
    /// chat is shown by then.
    private func send(_ message: Outbox.Outgoing, now: Bool) {
        let request: Request = now ? .sendNow(text: message.text, attachments: message.attachments)
            : .sendAttached(text: message.text, attachments: message.attachments)
        vm.deliver(request, undelivered: { [self] in
            let draft = Draft(text: message.text)
            if vm.state?.active == chat {
                restore(draft, files: message.attachments)
            } else {
                store.changeOutbox(chat) { $0.enqueue(draft, attachments: message.attachments) }
            }
        })
    }
}
