// The agents a chat asked: each finished `ask_agent` step with the calls its agent made,
// which the engine records just before it (`Engine+Agents.swift`).
import Foundation

/// One `ask_agent` call of the chat, finished or stopped.
public struct AgentRunRow: Sendable, Equatable, Identifiable {
    public enum Outcome: Sendable, Equatable {
        case done, failed, stopped
    }

    /// Place of the `ask_agent` step among the chat's steps.
    public let id: Int
    public let agent: String
    /// The first line of the task.
    public let task: String
    /// Calls the agent made.
    public let calls: Int
    public let outcome: Outcome
    /// Milliseconds the run took.
    public let elapsed: Int64

    static func runs(in messages: [Message]) -> [AgentRunRow] {
        var rows: [AgentRunRow] = []
        var index = 0
        for message in messages {
            var calls = 0
            for step in message.actions {
                defer { index += 1 }
                if step.agent != nil {
                    calls += 1
                    continue
                }
                if step.tool == AskAgentTool.name { rows.append(row(step, id: index, calls: calls)) }
                calls = 0
            }
        }
        return rows
    }

    private static func row(_ step: ActivityStep, id: Int, calls: Int) -> AgentRunRow {
        let arguments = step.arguments
            .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        let agent = (arguments["agent"] as? String).flatMap { $0.isBlank ? nil : $0 } ?? AgentBrief.general
        // Arguments past `ActivityStep.maxText` are cut and no longer parse: the summary
        // line still holds the task's start.
        let task = (arguments["task"] as? String) ?? step.command
        let outcome: Outcome = step.stopped ? .stopped : step.report.code == 0 ? .done : .failed
        return AgentRunRow(id: id, agent: agent,
                           task: task.split(whereSeparator: \.isNewline).first.map(String.init) ?? "",
                           calls: calls, outcome: outcome, elapsed: step.report.elapsed)
    }
}
