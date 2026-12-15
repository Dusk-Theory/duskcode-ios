// The task board in the v5 `tasks` table: one row per task, its JSON as the payload, in
// board order. A row's id is "<chat>/<task id>", so a fork's copy gets ids of its own.
import Foundation

extension SQLiteStore {
    public func tasks(chat: Int64) throws -> [AgentTask] {
        try locked { try tasksLocked(chat) }
    }

    public func setTasks(chat: Int64, tasks: [AgentTask]) throws {
        try locked {
            try db.transaction {
                guard try db.row("SELECT COUNT(*) FROM chats WHERE id=?", [.int(chat)], { try $0.int64(0) }) == 1 else {
                    throw DuskError.missingChat
                }
                try writeTasksLocked(chat, tasks)
            }
        }
    }

    /// Board rows that do not decode (written by something else) are left out.
    private func tasksLocked(_ chat: Int64) throws -> [AgentTask] {
        try db.query("SELECT payload FROM tasks WHERE chat=? ORDER BY position", [.int(chat)]) { try $0.string(0) }
            .compactMap { try? Self.decode(AgentTask.self, $0) }
    }

    private func writeTasksLocked(_ chat: Int64, _ tasks: [AgentTask]) throws {
        try db.execute("DELETE FROM tasks WHERE chat=?", [.int(chat)])
        for (position, task) in tasks.enumerated() {
            try db.execute("INSERT INTO tasks(id,chat,position,payload) VALUES(?,?,?,?)",
                           [.text("\(chat)/\(task.id)"), .int(chat), .int(Int64(position)), .text(Self.json(task))])
        }
    }

    /// Inside `fork`'s transaction: the fork starts with the board as it is now.
    func copyTasksLocked(from chat: Int64, to fork: Int64) throws {
        try writeTasksLocked(fork, try tasksLocked(chat))
    }
}
