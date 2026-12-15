// What the composer keeps per chat beside the typed text (`vm.draft`): long pastes held as
// chips and the messages queued while a turn runs. Drafts survive the app being killed
// (decision D13): a protected file outside the database, excluded from backup. Temporary
// chats (negative ids) never touch disk: their drafts stay in memory, as does every queue.
import DuskCore
import Foundation
import Observation

@MainActor @Observable
final class ComposerStore {
    static let shared = ComposerStore()

    private(set) var drafts: Drafts
    /// Drafts of temporary chats, never written.
    private var ephemeral: [Int64: Draft] = [:]
    private var outboxes: [Int64: Outbox] = [:]

    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let file: URL

    private init() {
        file = URL.applicationSupportDirectory.appending(path: "drafts.json")
        drafts = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Drafts.self, from: $0) } ?? Drafts()
    }

    // MARK: Drafts

    func pastes(_ chat: Int64) -> [String] { draft(chat).pastes }

    /// The stored text of a chat's draft, to put back after a relaunch.
    func storedText(_ chat: Int64) -> String { draft(chat).text }

    private func draft(_ chat: Int64) -> Draft {
        chat < 0 ? ephemeral[chat] ?? Draft() : drafts[chat]
    }

    func setText(_ text: String, chat: Int64) {
        var draft = self.draft(chat)
        guard draft.text != text else { return }
        draft.text = text
        update(draft, chat)
    }

    /// Keep `paste` as a chip when it is long; false when it belongs in the text instead.
    func takePaste(_ paste: String, chat: Int64) -> Bool {
        var draft = self.draft(chat)
        guard draft.takesAsChip(paste) else { return false }
        draft.pastes.append(paste)
        update(draft, chat)
        return true
    }

    func removePaste(at index: Int, chat: Int64) {
        var draft = self.draft(chat)
        guard draft.pastes.indices.contains(index) else { return }
        draft.pastes.remove(at: index)
        update(draft, chat)
    }

    func clear(_ chat: Int64) {
        update(Draft(), chat)
    }

    private func update(_ draft: Draft, _ chat: Int64) {
        if chat < 0 {
            ephemeral[chat] = draft.isEmpty ? nil : draft.bounded()
            return
        }
        drafts.set(draft, for: chat)
        scheduleSave()
    }

    /// Writes after a short quiet, off the main actor.
    private func scheduleSave() {
        saving?.cancel()
        let drafts = drafts
        let file = file
        saving = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) { Self.write(drafts, to: file) }.value
        }
    }

    private nonisolated static func write(_ drafts: Drafts, to file: URL) {
        guard let data = try? JSONEncoder().encode(drafts) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Writable while locked (a draft typed just before the lock), readable only after.
            try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            // A draft that cannot be stored stays in memory; nothing else depends on the file.
        }
    }

    // MARK: Queue

    func outbox(_ chat: Int64) -> Outbox { outboxes[chat] ?? Outbox() }

    @discardableResult
    func enqueue(_ text: String, chat: Int64) -> Bool {
        var box = outbox(chat)
        let queued = box.enqueue(text)
        outboxes[chat] = box
        return queued
    }

    func popNext(_ chat: Int64) -> String? {
        var box = outbox(chat)
        let item = box.pop()
        outboxes[chat] = box
        return item?.text
    }

    func popLast(_ chat: Int64) -> String? {
        var box = outbox(chat)
        let item = box.popLast()
        outboxes[chat] = box
        return item?.text
    }

    func remove(_ id: Int, chat: Int64) -> String? {
        var box = outbox(chat)
        let item = box.remove(id)
        outboxes[chat] = box
        return item?.text
    }

    func promote(_ id: Int, chat: Int64) {
        var box = outbox(chat)
        box.promote(id)
        outboxes[chat] = box
    }
}
