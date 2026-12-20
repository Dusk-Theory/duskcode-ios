// `tasks`: the agent's own board for the work of a chat (the original's board form). It
// writes down tasks with their steps, looks at the board, rewrites a task or a step, and
// marks a step or a whole task done. The board lives in the database, so it outlives a
// relaunch and a summary of the conversation.
import Foundation

public struct TasksTool: AgentTool {
    public static let name = "tasks"

    private let roles: String?
    public init() { roles = nil }
    init(roles: String) { self.roles = roles }

    public var name: String { Self.name }
    /// It keeps the chat's own records and touches no file.
    public var access: ToolAccess { .read }
    public var description: String {
        "Your board for this work: write down the tasks you set yourself, each with its steps, and mark them done as "
            + "you go. Plan with it before work of several steps, look at it after a pause or a summary of the "
            + "conversation, and mark a step done as soon as it is: the next step then starts, and the user sees how "
            + "long each one took. A task is done when all its steps are; mark it done yourself to close the rest. "
            + "Actions: add (task, items), add_items (id, items), show, start (id of a step to begin out of order), "
            + "done (id of a task or a step), edit (id, text)."
            + (roles.map { " Also delegate an open board task by id to a background agent with action delegate. "
                + "Use thread for follow-ups. Its answer arrives separately. Roles: " + $0 } ?? "")
    }

    public var schema: ToolSchema {
        let words = TaskBoard.maxCharacters * 4
        let actions = ["add", "add_items", "show", "start", "done", "edit"] + (roles == nil ? [] : ["delegate"])
        var fields: [ToolSchema.Field] = [
            .init("action", .choice(actions), required: true),
            .init("task", .string(maxBytes: words), about: "For add: the task in a few words."),
            .init("items", .texts(maxCount: TaskBoard.maxItems, maxBytes: words), about: "For add and add_items: the steps, in order."),
            .init("id", .string(maxBytes: 32), about: "For add_items: a task. For start: a step. For done and edit: a task or a step."),
            .init("text", .string(maxBytes: words), about: "For edit: the new words."),
        ]
        if roles != nil {
            fields.append(.init("agent", .string(maxBytes: 64), about: "Role for delegate, default general."))
            fields.append(.init("thread", .string(maxBytes: 128), about: "Existing agent thread ID."))
        }
        return ToolSchema(fields)
    }

    public func summary(_ arguments: ToolArguments) -> String {
        let action = arguments.string("action") ?? ""
        let subject = arguments.string("task") ?? arguments.string("id").map { "#" + $0 } ?? ""
        return (["Tasks:", action, subject].filter { !$0.isEmpty }).joined(separator: " ")
    }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let action = arguments.string("action") ?? "show"
        var board = TaskBoard(try await context.board.load())
        let now = context.stamp
        func needed(_ field: String) throws -> String {
            guard let value = arguments.string(field) else { throw ToolFailure("\(action) needs \(field)") }
            return value
        }
        switch action {
        case "delegate":
            guard roles != nil else { throw ToolFailure("delegation unavailable") }
            let id = try needed("id")
            guard let task = board.tasks.first(where: { $0.id == id && !$0.done }) else {
                throw ToolFailure("delegate needs an open task ID")
            }
            let steps = task.items.filter { !$0.done }.map { "- " + $0.text }
            let brief = (["Board task #\(id): " + task.text] + steps).joined(separator: "\n")
            guard brief.utf8.count <= AskAgentTool.maxTask else { throw ToolFailure("split this task before delegation") }
            let ask = AgentAsk(agent: arguments.string("agent"), task: brief, thread: arguments.string("thread"))
            return ToolOutput(text: try await context.agents.ask(ask))
        case "add": try board.add(try needed("task"), items: arguments.texts("items") ?? [], now: now)
        case "add_items": try board.addItems(try needed("id"), arguments.texts("items") ?? [], now: now)
        case "start": try board.start(try needed("id"), now: now)
        case "done": try board.complete(try needed("id"), now: now)
        case "edit": try board.edit(try needed("id"), text: try needed("text"))
        default: return ToolOutput(text: board.text)
        }
        try await context.board.save(board.tasks)
        return ToolOutput(text: board.text)
    }
}
