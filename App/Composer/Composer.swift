// The message box as the original lays it out: one card with the chat's mode
// when it is not Main, the pastes, the field and a row [+] [access] … [history] [context
// ring] [send/stop]; under it [project] … [model]. On iPad the history and the ring stand in side columns. Typed during a turn, a
// message waits in a queue and goes when the turn ends. `/commands` open the app's own
// places and `@name` offers the saved snippets; nothing typed here reaches a shell.
import DuskCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Composer: View {
    let vm: ChatViewModel
    let s: Snapshot
    let show: (Page) -> Void

    /// With the software keyboard up the row under the card makes way on iPhone.
    @Environment(\.keyboardShown) private var keyboard
    @Environment(\.horizontalSizeClass) private var width
    @ScaledMetric(relativeTo: .body) private var placeholderSize: CGFloat = 16
    @State private var focused = false
    @State private var cursor = 0
    @State private var height: CGFloat = 44
    @State private var history = false
    /// The + menu's choice, for `attachmentPickers`.
    @State private var picking: AttachmentSource?
    /// Names of the saved snippets, offered after `@`; read again each time the field gains focus.
    @State private var snippets: [String] = []

    private var store: ComposerStore { .shared }
    private var chat: Int64 { s.active }
    private var busy: Bool { s.generating != nil }
    private var side: Bool { width == .regular }
    private var under: Bool { side || !keyboard }

    var body: some View {
        let outbox = store.outbox(chat)
        VStack(spacing: 0) {
            if !outbox.isEmpty {
                OutboxList(items: outbox.items, edit: editQueued, sendNow: sendNow,
                           remove: { _ = store.remove($0, chat: chat) })
                    .entrance(.rise)
            }
            HStack(alignment: .bottom, spacing: 6) {
                if side { historyButton.padding(.bottom, under ? 46 : 2).frame(width: 44) }
                VStack(spacing: 0) {
                    card
                    if under {
                        HStack(spacing: 0) {
                            ProjectChip(s: s, show: show)
                            Spacer(minLength: 8)
                            ModelChip(s: s, show: show)
                        }
                        .padding(.horizontal, 2)
                    }
                }
                if side { ring.padding(.bottom, under ? 46 : 2).frame(width: 44) }
            }
            .padding(EdgeInsets(top: 4, leading: side ? 6 : 12, bottom: keyboard ? 4 : 6, trailing: side ? 6 : 12))
        }
        .motion(Motion.smooth, value: keyboard)
        .motion(Motion.smooth, value: outbox.items.count)
        .sheet(isPresented: $history) { HistorySheet(s: s) }
        .attachmentPickers($picking, vm: vm)
        .onChange(of: vm.draft) { _, text in store.setText(text, chat: chat) }
        .onChange(of: focused, initial: true) { _, now in
            if now { Haptics.prepare(.send) }
            if now || snippets.isEmpty { Task { snippets = await vm.prompts().snippets.map(\.name) } }
        }
        .onChange(of: s.active, initial: true) { restoreDraft() }
        .onChange(of: s.generating) { _, running in
            if running == nil { sendQueued() }
        }
    }

    // MARK: Card

    private var card: some View {
        let shape = RoundedRectangle.rounded(.bubble)
        let pastes = store.pastes(chat)
        let suggestions = suggestions
        return VStack(spacing: 0) {
            if s.mode != .main {
                ModeTag(mode: s.mode) { show(.permissions) }.entrance(.rise)
            }
            if !vm.attachments.isEmpty || vm.attaching > 0 {
                AttachmentStrip(attachments: vm.attachments, pending: vm.attaching, url: vm.sourceURL, remove: vm.detach)
                    .entrance(.rise)
            }
            if !pastes.isEmpty {
                PasteChips(pastes: pastes) { store.removePaste(at: $0, chat: chat) }
                    .entrance(.rise)
            }
            field
            HStack(spacing: 2) {
                ComposerPlus(attach: { picking = $0 }, paste: pasteClipboard, examples: { show(.prompts) })
                AccessChip(s: s, vm: vm, show: show)
                Spacer(minLength: 4)
                if !side {
                    historyButton
                    ring
                }
                sendButtons
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
            .motion(Motion.snappy, value: busy)
        }
        .background {
            shape.fill(Dusk.surface)
                .shadow(color: focused ? Dusk.accent.opacity(0.13) : .black.opacity(0.07), radius: 10, y: 3)
        }
        .overlay(shape.strokeBorder(focused ? Dusk.accent.opacity(0.68) : Dusk.line, lineWidth: focused ? 1.5 : 1))
        .overlay(alignment: .topLeading) {
            if !suggestions.isEmpty {
                SuggestionMenu(items: suggestions, choose: choose)
                    .alignmentGuide(.top) { $0[.bottom] + 6 }
                    .entrance(.pop)
            }
        }
        .motion(Motion.snappy, value: focused)
        .motion(Motion.snappy, value: s.mode)
        .motion(Motion.snappy, value: suggestions.isEmpty)
        .motion(Motion.smooth, value: vm.attachments.count + vm.attaching + pastes.count)
        .motion(Motion.smooth, value: height)
    }

    private var field: some View {
        ComposerField(text: Binding(get: { vm.draft }, set: { vm.edit($0) }), cursor: $cursor, height: $height,
                      focused: $focused, maxLines: keyboard && !side ? 5 : 10, keys: keys)
            .frame(height: height)
            .padding(.horizontal, 12)
            .padding(.top, 5)
            .overlay(alignment: .topLeading) {
                if vm.draft.isEmpty {
                    Text(uiString("ask_code", table: .composer))
                        .font(Dusk.text(placeholderSize))
                        .foregroundStyle(Dusk.muted)
                        .lineLimit(1)
                        .padding(.horizontal, 16)
                        .padding(.top, 15)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private var keys: ComposerField.Keys {
        ComposerField.Keys(
            send: submit,
            paste: { store.takePaste($0, chat: chat) },
            pasteImage: pasteImage,
            tab: {
                guard let first = suggestions.first else { return false }
                choose(first)
                return true
            },
            escape: { focused = false },
            upOnEmpty: {
                guard let text = store.popLast(chat) else { return false }
                vm.edit(text)
                return true
            })
    }

    // MARK: Controls

    private var ring: some View {
        ContextRing(meter: ContextMeter(used: (vm.estimate ?? s.usage).total, limit: s.settings.autoLimit)) {
            show(.context)
        }
    }

    @ViewBuilder private var historyButton: some View {
        if s.messages.count > 1 {
            Button {
                Haptics.play(.tap)
                history = true
            } label: {
                Glyph(symbol: "clock.arrow.circlepath", size: 18, color: Dusk.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.icon))
            .duskHover()
            .accessibilityLabel(uiString("message_history", table: .chat))
            .accessibilityIdentifier("history")
        }
    }

    /// Send; Stop while a turn runs and nothing is typed; with text during a turn, Send
    /// queues it and a quiet Stop stands beside.
    @ViewBuilder private var sendButtons: some View {
        let typed = !Draft(text: vm.draft, pastes: store.pastes(chat)).isEmpty || !vm.attachments.isEmpty
        if busy, typed {
            Button {
                Haptics.play(.stop)
                vm.execute(.stop)
            } label: {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Dusk.secondary).frame(width: 11, height: 11)
                    .frame(width: 32, height: 32)
                    .background(Dusk.raised, in: Circle())
                    .frame(width: 40, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable(.icon))
            .entrance(.pop)
            .accessibilityLabel(uiString("stop", table: .common))
        }
        Button {
            if busy, !typed {
                Haptics.play(.stop)
                vm.execute(.stop)
            } else {
                submit()
            }
        } label: {
            ZStack {
                Circle().fill(typed || busy ? Dusk.amber : Dusk.raised).frame(width: 36, height: 36)
                if busy, !typed {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Dusk.onAccent).frame(width: 13, height: 13)
                        .entrance(.pop)
                } else {
                    Glyph("arrow_up", size: 20, color: typed ? Dusk.onAccent : Dusk.muted)
                        .entrance(.pop)
                    if busy {
                        Glyph(symbol: "clock.fill", size: 10, color: Dusk.onAccent).offset(x: 11, y: 11)
                            .entrance(.pop)
                    }
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .motion(Motion.snappy, value: typed)
            .motion(Motion.snappy, value: busy)
        }
        .buttonStyle(.pressable(.icon))
        .disabled(!typed && !busy)
        .accessibilityLabel(busy && typed ? uiString("queue", table: .composer)
            : uiString(busy ? "stop" : "send", table: .common))
        .accessibilityIdentifier("send")
    }

    // MARK: Suggestions

    private var suggestions: [Suggestion] {
        guard focused else { return [] }
        let text = vm.draft
        let commands = SlashCommand.matches(text)
        if !commands.isEmpty { return commands.map { Suggestion(kind: .command, value: $0) } }
        guard let word = Mention.word(in: text, cursor: cursor) else { return [] }
        return Mention.matches(word.typed, names: snippets).map { Suggestion(kind: .mention(word.range), value: $0) }
    }

    private func choose(_ suggestion: Suggestion) {
        Haptics.play(.select)
        switch suggestion.kind {
        case .command:
            let text = suggestion.value + " "
            vm.edit(text)
            cursor = text.utf16.count
        case let .mention(range):
            guard range.upperBound <= vm.draft.endIndex else { return }
            let done = Mention.complete(vm.draft, range: range, name: suggestion.value)
            vm.edit(done.text)
            cursor = done.cursor
        }
    }

    // MARK: Sending

    private func submit() {
        let draft = Draft(text: vm.draft, pastes: store.pastes(chat))
        let attachments = vm.attachments
        guard !draft.isEmpty || !attachments.isEmpty else { return }
        if draft.pastes.isEmpty, attachments.isEmpty, let command = SlashCommand.parse(draft.text) {
            Haptics.play(.tap)
            vm.edit("")
            run(command)
            return
        }
        guard s.remote else {
            Haptics.play(.warning)
            show(.provider)
            return
        }
        let text = draft.flat()
        let chat = chat
        // Files go only with a message sent now; queued messages carry text.
        if busy {
            guard !draft.isEmpty else { return }
            if store.enqueue(text, chat: chat) {
                Haptics.play(.send)
                vm.edit("")
                store.clear(chat)
            }
            return
        }
        let typed = vm.draft
        Haptics.play(.send)
        vm.execute(attachments.isEmpty ? .send(text: text) : .sendAttached(text: text, attachments: attachments)) { [vm] in
            if vm.draft == typed { vm.edit("") }
            if !draft.pastes.isEmpty { store.clear(chat) }
        }
    }

    /// The turn ended: the first queued message goes, unless the turn failed.
    private func sendQueued() {
        guard vm.error == nil, s.remote, let text = store.popNext(chat) else { return }
        vm.execute(.send(text: text))
    }

    private func editQueued(_ id: Int) {
        guard let text = store.remove(id, chat: chat) else { return }
        Haptics.play(.tap)
        vm.edit([vm.draft, text].filter { !$0.isBlank }.joined(separator: "\n"))
        focused = true
    }

    /// The message goes first: it is sent now, or the running turn is stopped and it follows.
    private func sendNow(_ id: Int) {
        Haptics.play(.send)
        store.promote(id, chat: chat)
        if busy {
            vm.execute(.stop)
        } else {
            sendQueued()
        }
    }

    private func run(_ command: SlashCommand) {
        switch command {
        case .new: vm.execute(.new)
        case let .model(name):
            if let name, s.remote {
                var policy = s.policy
                policy.model = name
                vm.execute(.context(chat: s.active, policy: policy))
            } else {
                show(s.remote ? .model : .provider)
            }
        case let .effort(level):
            if let level, Settings.efforts.contains(level) {
                var policy = s.policy
                policy.effort = level
                vm.execute(.context(chat: s.active, policy: policy))
            } else {
                show(.effort)
            }
        case .context: show(.context)
        case .history: history = true
        case .settings: show(.settings)
        case .projects: show(.projects)
        case .rename: show(.rename)
        case .terminal: show(.terminal)
        case .changes: show(.changes)
        }
    }

    // MARK: Drafts

    /// A chat shown again (or after a relaunch) gets its stored draft back.
    private func restoreDraft() {
        guard vm.draft.isEmpty else { return }
        let stored = store.storedText(chat)
        if !stored.isEmpty { vm.edit(stored) }
    }

    private func pasteClipboard() {
        if pasteImage() { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            Haptics.play(.warning)
            return
        }
        Haptics.play(.copy)
        if !store.takePaste(text, chat: chat) {
            vm.edit(vm.draft + text)
        }
        focused = true
    }

    /// A picture on the pasteboard (and no text) becomes an attachment.
    private func pasteImage() -> Bool {
        guard PastedImage.available, !UIPasteboard.general.hasStrings, let image = PastedImage.take() else { return false }
        Haptics.play(.copy)
        vm.attach(image.data, name: "Pasted." + (UTType(image.type)?.preferredFilenameExtension ?? "png"), type: image.type)
        return true
    }
}
