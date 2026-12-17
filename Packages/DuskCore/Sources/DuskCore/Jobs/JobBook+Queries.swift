// Reading and stopping the book's jobs, the messages they leave, and the file they are kept in.
import Foundation

extension JobBook {
    /// The chat's jobs, oldest first.
    public func jobs(chat: Int64) -> [JobRecord] {
        state.withLock { $0.records.filter { $0.chat == chat } }
    }

    /// Jobs running now in all chats.
    public var running: Int {
        state.withLock { $0.records.filter(\.running).count }
    }

    /// The job `id` of `chat`. Throws `ToolFailure` for an id the chat does not have.
    public func job(chat: Int64, id: String) throws -> JobRecord {
        guard let record = jobs(chat: chat).first(where: { $0.id == id }) else {
            throw ToolFailure("no background job \(id) in this chat")
        }
        return record
    }

    /// What a job printed: live while it runs, its result after.
    public func printed(chat: Int64, id: String) throws -> String {
        let record = try job(chat: chat, id: id)
        let live = state.withLock { $0.live[id] }
        guard record.running, let live else { return record.output }
        return "stdout:\n\(live.stdout.text)\nstderr:\n\(live.stderr.text)"
    }

    /// Ask the job's command to stop; it ends as cancelled and its chat is told as usual.
    public func cancel(chat: Int64, id: String) throws -> String {
        let record = try job(chat: chat, id: id)
        guard record.running else { return "job \(id) is already finished" }
        state.withLock { $0.live[id]?.cancel }?()
        return "cancellation requested for job \(id)"
    }

    /// Stop the chat's jobs and forget them and their messages: the chat is gone.
    public func forget(chat: Int64) {
        let stops = state.withLock { state in
            let stops = state.records.filter { $0.chat == chat && $0.running }.compactMap { state.live[$0.id]?.cancel }
            state.records.removeAll { $0.chat == chat }
            state.pending.removeAll { $0.chat == chat }
            return stops
        }
        stops.forEach { $0() }
        save()
        changed()
    }

    // MARK: Messages of finished jobs

    /// The chats with messages waiting, in the order the jobs ended.
    public var waiting: [Int64] {
        state.withLock { state in
            var seen = Set<Int64>()
            return state.pending.map(\.chat).filter { seen.insert($0).inserted }
        }
    }

    /// Take the messages waiting for `chat`, in the order the jobs ended.
    public func take(chat: Int64) -> [String] {
        let taken = state.withLock { state in
            let taken = state.pending.filter { $0.chat == chat }.map(\.content)
            state.pending.removeAll { $0.chat == chat }
            return taken
        }
        if !taken.isEmpty { save() }
        return taken
    }

    // MARK: File

    struct Saved: Codable {
        var records: [JobRecord]
        var pending: [JobMessage]
    }

    static func load(_ file: URL) -> Saved? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// Write the saved chats' jobs and messages; a temporary chat's live in memory only. A
    /// failed write only loses what the next start would learn.
    func save() {
        guard let file else { return }
        // One writer at a time, each with the state as it is then: the last write is the newest.
        saving.withLock {
            let saved = state.withLock {
                Saved(records: $0.records.filter { $0.chat > 0 }, pending: $0.pending.filter { $0.chat > 0 })
            }
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
