// The chat's agents as the side panel lists them (the original's subagents stage): each
// agent under the one that asked it, with what it does now and the steps it made.
import Foundation

/// One agent of the panel's list: its record and how deep it sits under the chat.
public struct AgentRow: Sendable, Equatable, Identifiable {
    public let record: AgentRecord

    public var id: String { record.id }
    /// The first line of its latest task.
    public var task: String {
        record.task.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    /// What it does now: the call it makes, else the note of its phase; nil once it ended.
    public var activity: String? {
        guard record.status.busy else { return nil }
        if let call = record.current { return call.text }
        return record.note.isBlank ? nil : record.note
    }

    /// Its steps in the chat's activity, oldest first: the engine records them under its name.
    public func steps(in messages: [Message]) -> [ActivityStep] {
        messages.flatMap(\.actions).filter { $0.agent == record.name }
    }
}

public enum AgentTree {
    /// `records` with each agent under the one that asked it, oldest first at each level.
    /// An agent whose asker is not among them stands at the top.
    public static func rows(_ records: [AgentRecord]) -> [AgentRow] {
        let ids = Set(records.map(\.id))
        var rows: [AgentRow] = []
        func add(_ parent: String?) {
            for record in records where record.parent.flatMap({ ids.contains($0) ? $0 : nil }) == parent {
                rows.append(AgentRow(record: record))
                add(record.id)
            }
        }
        add(nil)
        return rows
    }
}
