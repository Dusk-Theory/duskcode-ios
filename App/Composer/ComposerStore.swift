// What the composer keeps per chat beside the typed text (`vm.draft`): long pastes held as
// chips and the messages queued while a turn runs. Drafts and queues survive the app being
// killed (decision D13): protected files outside the database, excluded from backup.
// Temporary chats (negative ids) never touch disk: their drafts and queues stay in memory.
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
    @ObservationIgnored private let queueFile: URL

    private init() {
        file = URL.applicationSupportDirectory.appending(path: "drafts.json")
        queueFile = URL.applicationSupportDirectory.appending(path: "queued.json")
        drafts = Self.read(Drafts.self, from: file) ?? Drafts()
        outboxes = Self.read([Int64: Outbox].self, from: queueFile) ?? [:]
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

    /// Put a whole draft in place, as when a queued message comes back into the box.
    func set(_ draft: Draft, chat: Int64) {
        update(draft, chat)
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
        let (drafts, file, queueFile) = (drafts, file, queueFile)
        let queues = outboxes.filter { $0.key >= 0 }
        saving = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                Self.write(drafts, to: file)
                Self.write(queues, to: queueFile)
            }.value
        }
    }

    private nonisolated static func read<T: Decodable>(_ type: T.Type, from file: URL) -> T? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private nonisolated static func write(_ value: some Encodable, to file: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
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

    /// Change a chat's queue; a saved chat's queue is written as its draft is.
    @discardableResult
    func changeOutbox<T>(_ chat: Int64, _ change: (inout Outbox) -> T) -> T {
        var box = outbox(chat)
        let result = change(&box)
        outboxes[chat] = box.isEmpty ? nil : box
        if chat >= 0 { scheduleSave() }
        return result
    }
}
