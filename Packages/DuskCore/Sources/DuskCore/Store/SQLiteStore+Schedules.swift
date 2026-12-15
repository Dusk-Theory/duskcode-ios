// Scheduled tasks in the v6 `schedules` table, sealed as `schedule:<id>`. When a task runs
// next is `Timetable`'s decision; this file only keeps what it is told.
import Foundation

extension SQLiteStore {
    /// Title, prompt and repeat, as the `payload` column holds them.
    private struct Payload: Codable {
        var title: String
        var prompt: String
        var repeats: Repeat
    }

    private static func scheduleRecord(_ id: String) -> String { "schedule:\(id)" }

    /// The sealed fields of a task: what it runs, where, and whether it runs at all.
    private static func scheduleFields(project: Int64, payload: String, enabled: Bool) -> [String] {
        [String(project), payload, enabled ? "1" : "0"]
    }

    /// Tasks whose seal verifies; any other is removed here.
    public func schedules() throws -> [Schedule] {
        try locked {
            let rows = try db.query("""
                SELECT id,project,chat,payload,enabled,next,last,last_chat,mac FROM schedules
                LEFT JOIN seals ON record='schedule:'||id
                ORDER BY next IS NULL, next, created, id
                """) { row in
                (id: try row.string(0), project: try row.int64(1), chat: row.optionalInt64(2), payload: try row.string(3),
                 enabled: try row.bool(4), next: row.optionalInt64(5), last: row.optionalInt64(6),
                 lastChat: row.optionalInt64(7), mac: row.optionalString(8))
            }
            var verified: [Schedule] = []
            for row in rows {
                let record = Self.scheduleRecord(row.id)
                let fields = Self.scheduleFields(project: row.project, payload: row.payload, enabled: row.enabled)
                guard sealer.verify(row.mac, record, fields),
                      let payload = try? Self.decode(Payload.self, row.payload) else {
                    try db.execute("DELETE FROM schedules WHERE id=?", [.text(row.id)])
                    try unsealLocked(record)
                    tampering.insert(.schedule)
                    continue
                }
                verified.append(Schedule(id: row.id, project: row.project, chat: row.chat, title: payload.title,
                                         prompt: payload.prompt, repeats: payload.repeats, enabled: row.enabled,
                                         next: row.next, last: row.last, lastChat: row.lastChat))
            }
            return verified
        }
    }

    public func saveSchedule(_ schedule: Schedule, created: Int64?) throws {
        let payload = try Self.json(Payload(title: schedule.title, prompt: schedule.prompt, repeats: schedule.repeats))
        try locked {
            try db.transaction {
                guard try db.row("SELECT COUNT(*) FROM projects WHERE id=?", [.int(schedule.project)], { try $0.int64(0) }) == 1
                else { throw DuskError.stale }
                let chat = try existingChatLocked(schedule.chat)
                let lastChat = try existingChatLocked(schedule.lastChat)
                try db.execute("""
                    INSERT INTO schedules(id,project,chat,payload,enabled,next,last,last_chat,created)
                    VALUES(?,?,?,?,?,?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET project=excluded.project, chat=excluded.chat,
                        payload=excluded.payload, enabled=excluded.enabled, next=excluded.next,
                        last=excluded.last, last_chat=excluded.last_chat
                    """, [.text(schedule.id), .int(schedule.project), .optional(chat), .text(payload),
                          .bool(schedule.enabled), .optional(schedule.next), .optional(schedule.last),
                          .optional(lastChat), .int(created ?? 0)])
                try sealLocked(Self.scheduleRecord(schedule.id),
                               Self.scheduleFields(project: schedule.project, payload: payload, enabled: schedule.enabled))
            }
        }
    }

    public func deleteSchedule(_ id: String) throws {
        try locked {
            try db.transaction {
                _ = try db.execute("DELETE FROM schedules WHERE id=?", [.text(id)])
                try unsealLocked(Self.scheduleRecord(id))
            }
        }
    }

    /// Before a project goes: its tasks go with it (`ON DELETE CASCADE`), so their seals do too.
    func unsealSchedulesLocked(project: Int64) throws {
        try db.execute("DELETE FROM seals WHERE record IN (SELECT 'schedule:'||id FROM schedules WHERE project=?)",
                       [.int(project)])
    }

    /// `chat` when it is a saved chat that exists, else nil.
    private func existingChatLocked(_ chat: Int64?) throws -> Int64? {
        guard let chat, chat > 0 else { return nil }
        let found = try db.row("SELECT COUNT(*) FROM chats WHERE id=?", [.int(chat)]) { try $0.int64(0) }
        return found == 1 ? chat : nil
    }

    /// Inside `adoptLocked`: seal every task as it is stored now.
    func adoptSchedulesLocked() throws {
        let rows = try db.query("SELECT id,project,payload,enabled FROM schedules") {
            (try $0.string(0), try $0.int64(1), try $0.string(2), try $0.bool(3))
        }
        for (id, project, payload, enabled) in rows {
            try sealLocked(Self.scheduleRecord(id), Self.scheduleFields(project: project, payload: payload, enabled: enabled))
        }
    }
}
