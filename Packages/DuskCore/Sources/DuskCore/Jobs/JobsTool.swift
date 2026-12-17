// `jobs`: the model's view of its chat's background commands, which the `JobBook` keeps
// (the original's tools/console/jobs.rs).
import Foundation

public struct JobsTool: AgentTool {
    public static let name = "jobs"

    public init() {}

    public var name: String { Self.name }
    /// It reads and stops only the chat's own jobs.
    public var access: ToolAccess { .read }
    public var schema: ToolSchema {
        ToolSchema([
            .init("action", .choice(["list", "status", "output", "cancel"]), required: true),
            .init("job_id", .string(maxBytes: 64), about: "Required except for list."),
        ])
    }

    public var description: String {
        "List, inspect output/status, or cancel this chat's background commands. Results are delivered automatically; "
            + "polling is optional. Output keeps at most 32 KiB per stream. Finished job history is bounded and older "
            + "IDs expire."
    }

    public func summary(_ arguments: ToolArguments) -> String {
        [arguments.string("action"), arguments.string("job_id")].compactMap { $0 }.joined(separator: " ")
    }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        guard let book = context.jobs else { throw ToolFailure("background jobs are not available here") }
        let action = arguments.string("action") ?? ""
        let id = arguments.string("job_id")
        if action == "list" {
            guard id == nil else { throw ToolFailure("list does not accept job_id") }
            let jobs = book.jobs(chat: context.chat)
            guard !jobs.isEmpty else { return ToolOutput(text: "no background jobs") }
            return ToolOutput(text: jobs.map { "\($0.id): \($0.status.rawValue) - \($0.name) - \($0.command.prefix(120))" }
                .joined(separator: "\n"))
        }
        guard let id else { throw ToolFailure("job_id is required") }
        switch action {
        case "cancel":
            return ToolOutput(text: try book.cancel(chat: context.chat, id: id))
        case "status":
            return ToolOutput(text: "\(id): \(try book.job(chat: context.chat, id: id).status.rawValue)")
        default:
            let status = try book.job(chat: context.chat, id: id).status.rawValue
            return ToolOutput(text: "job \(id): \(status)\n\(try book.printed(chat: context.chat, id: id))")
        }
    }
}
