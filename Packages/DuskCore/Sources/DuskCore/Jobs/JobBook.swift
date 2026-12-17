// Background commands of the chats (the original's runtime/jobs/manager.rs). A terminal call
// with `background=true`, or a running command the user sends to the background, becomes a
// job: the book owns it from then on, so the end of the call, the turn or a stop does not
// drop it. The app runs the command (`launch`), feeds what it prints and reports its end;
// the book keeps the limits, the bounded history and the messages finished jobs leave for
// their chats, which the engine hands to the agent (`Engine+Jobs.swift`). Jobs and messages
// are kept in a file, so a job that was running when the app stopped is marked interrupted
// at the next start and its chat is told; it never runs again.
import Foundation
import os

public final class JobBook: Sendable {
    /// Most jobs running at once in the app, and in one chat; most bytes of a command.
    public static let maxRunning = 64
    public static let maxRunningPerChat = 8
    public static let maxCommandBytes = 16 * 1024
    /// How long a command the user sent to the background may still run (the original's
    /// longest command time limit).
    public static let adoptedSeconds = 600
    /// Finished jobs kept, per chat and in all; older ones are forgotten (their message stays).
    static let keptPerChat = 32
    static let keptOverall = 128

    /// What the app lends a running job: the way to stop its command.
    public struct Control: Sendable {
        public var cancel: @Sendable () -> Void

        public init(cancel: @escaping @Sendable () -> Void) {
            self.cancel = cancel
        }
    }

    struct Live: Sendable {
        var stdout = JobStream()
        var stderr = JobStream()
        var cancel: (@Sendable () -> Void)?
    }

    struct State: Sendable {
        var records: [JobRecord] = []
        var live: [String: Live] = [:]
        var pending: [JobMessage] = []
        var onChange: (@Sendable () -> Void)?
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    let saving = NSLock()
    let file: URL?
    let now: @Sendable () -> Date

    /// `file` nil keeps everything in memory (tests, previews). Jobs the file lists as running
    /// were cut off by the app's end: they become interrupted and their chats are told.
    public init(file: URL? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.file = file
        self.now = now
        guard let saved = file.flatMap(Self.load) else { return }
        state.withLock { state in
            state.records = saved.records
            state.pending = saved.pending
            for index in state.records.indices where state.records[index].status == .running {
                Self.close(&state, index, status: .interrupted, output: JobReport.interrupted, at: stamp)
            }
        }
        save()
    }

    /// Called whenever a job starts or ends, off any actor; the engine sets it.
    public func observe(_ change: @escaping @Sendable () -> Void) {
        state.withLock { $0.onChange = change }
    }

    var stamp: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }

    // MARK: Starting and ending

    /// Whether one more job may start in `chat`; the words for the model when not.
    public func refusal(chat: Int64) -> String? {
        state.withLock { Self.refusal($0, chat: chat) }
    }

    private static func refusal(_ state: State, chat: Int64) -> String? {
        let running = state.records.filter { $0.status == .running }
        if running.count >= maxRunning { return "at most \(maxRunning) background jobs may run" }
        if running.filter({ $0.chat == chat }).count >= maxRunningPerChat {
            return "at most \(maxRunningPerChat) background jobs may run in this chat"
        }
        return nil
    }

    /// Record a job of `chat` and have `launch` start (or take over) its command with the new
    /// id. Throws `ToolFailure` past a limit, and when `launch` throws, which leaves nothing.
    /// An empty `name` is made from the command.
    public func start(chat: Int64, name: String, command: String, call: Int64? = nil,
                      launch: (_ id: String) throws -> Control) throws -> String {
        guard command.utf8.count <= Self.maxCommandBytes else { throw ToolFailure("background command exceeds 16 KiB") }
        guard name.unicodeScalars.count <= JobName.maxCharacters else { throw ToolFailure("background job name is too long") }
        let id = UUID().uuidString.lowercased()
        let record = JobRecord(id: id, chat: chat, name: name.isEmpty ? JobName.from(command: command) : name,
                               command: command, status: .running, started: stamp, call: call)
        try state.withLock { state in
            if let refusal = Self.refusal(state, chat: chat) { throw ToolFailure(refusal) }
            Self.prune(&state, chat: chat)
            state.records.append(record)
            state.live[id] = Live()
        }
        let control: Control
        do {
            control = try launch(id)
        } catch {
            state.withLock { state in
                state.records.removeAll { $0.id == id }
                state.live[id] = nil
            }
            throw error
        }
        // The command may have ended already; then there is nothing left to stop.
        state.withLock { $0.live[id]?.cancel = control.cancel }
        save()
        changed()
        return id
    }

    /// What the job's command printed, as it streams.
    public func feed(_ id: String, _ bytes: Data, stderr: Bool = false) {
        state.withLock { state in
            if stderr { state.live[id]?.stderr.push(bytes) } else { state.live[id]?.stdout.push(bytes) }
        }
    }

    /// The command ended: the job keeps its result and its chat gets the message, once.
    public func finish(_ id: String, _ end: JobEnd) {
        let done = state.withLock { state -> Bool in
            guard let live = state.live.removeValue(forKey: id),
                  let index = state.records.firstIndex(where: { $0.id == id && $0.status == .running }) else { return false }
            let (status, output) = JobReport.result(end, stdout: live.stdout.text, stderr: live.stderr.text)
            Self.close(&state, index, status: status, output: output, at: stamp)
            return true
        }
        guard done else { return }
        save()
        changed()
    }

    /// Mark the job ended and queue its message.
    private static func close(_ state: inout State, _ index: Int, status: JobStatus, output: String, at time: Int64) {
        state.records[index].status = status
        state.records[index].output = output
        state.records[index].finished = time
        let record = state.records[index]
        let content = JobReport.message(job: record.id, name: record.name, status: status, output: output)
        state.pending.append(JobMessage(chat: record.chat, job: record.id, content: content))
    }

    /// Forget the oldest finished jobs past the bounds, before one more is added.
    private static func prune(_ state: inout State, chat: Int64) {
        func dropOldest(keeping limit: Int, where belongs: (JobRecord) -> Bool) {
            let mine = state.records.filter(belongs)
            guard mine.count >= limit else { return }
            let old = Set(mine.dropLast(limit - 1).filter { $0.status != .running }.map(\.id))
            state.records.removeAll { old.contains($0.id) }
        }
        dropOldest(keeping: keptPerChat) { $0.chat == chat }
        dropOldest(keeping: keptOverall) { _ in true }
    }

    func changed() {
        state.withLock { $0.onChange }?()
    }
}

/// A background job as the book keeps it and the side panel lists it.
public struct JobRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var chat: Int64
    /// What the job does: the name the model gave it, or the start of its command.
    public var name: String
    public var command: String
    public var status: JobStatus
    /// The result once it ended (exit line and streams); empty while it runs.
    public var output = ""
    /// Unix milliseconds.
    public var started: Int64
    public var finished: Int64?
    /// The terminal call it came from (`Command.id`); nil when unknown.
    public var call: Int64?

    public var running: Bool { status == .running }
}

/// What a finished job leaves for its chat until the agent takes it.
struct JobMessage: Codable, Sendable, Equatable {
    var chat: Int64
    var job: String
    var content: String
}
