// The tools only an agent has (the original's tools/agents/message_parent.rs and
// agent_state.rs): writing to the thread that asked it while it works, and saying where in
// its task it is. Not in the catalog, so a chat is never offered them: the engine adds them
// to an agent's request and answers their calls itself (`Engine+AgentRun.swift`).
import Foundation

public struct MessageParentTool: AgentTool {
    public static let name = "message_parent"
    static let maxText = 64 * 1024

    public init() {}

    public var name: String { Self.name }
    public var access: ToolAccess { .read }
    public var schema: ToolSchema {
        ToolSchema([.init("text", .string(maxBytes: Self.maxText), required: true, about: "The message.")])
    }

    public var description: String {
        "Write to the agent that gave you your task, while you work: a question, a finding it should know now, how far "
            + "you are. It reads the message between its steps. Your final answer reaches it on its own, so do not send "
            + "that too."
    }

    public func summary(_ arguments: ToolArguments) -> String {
        String((arguments.string("text") ?? "").split(whereSeparator: \.isNewline).first?.prefix(120) ?? "")
    }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        throw ToolFailure("only an agent can write to the thread that asked it")
    }
}

public struct AgentStateTool: AgentTool {
    public static let name = "agent_state"
    static let maxNote = 300

    public init() {}

    public var name: String { Self.name }
    public var access: ToolAccess { .read }
    public var schema: ToolSchema {
        ToolSchema([
            .init("phase", .choice(AgentPhase.allCases.map(\.rawValue)), required: true),
            .init("note", .string(maxBytes: 1024), about: "What is happening, in a few words, for the asker to see."),
        ])
    }

    public var description: String {
        "Say where you are in your task: planning (reading and deciding how), executing (doing the work), reviewing "
            + "(checking what you did against the task), done, or paused (waiting on something). Work goes planning, "
            + "executing, reviewing, done; from reviewing you may go back to executing to fix what the review found. "
            + "Optional: the runtime starts the task in planning and marks it done when you answer; call this only to "
            + "pause or to show progress in a long task."
    }

    public func summary(_ arguments: ToolArguments) -> String {
        [arguments.string("phase"), arguments.string("note")].compactMap { $0 }.joined(separator: ": ")
    }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        throw ToolFailure("only an agent has a phase")
    }
}
