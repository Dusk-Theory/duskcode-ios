// The agent's task board for a chat, as in the original (`tools/harness/tasks`): tasks it
// set itself, each with steps that run one after another and are timed. Pure rules; the
// store keeps the board and the `tasks` tool changes it.
import Foundation

/// One step of a task. Times are Unix milliseconds.
public struct TaskItem: Codable, Sendable, Equatable, Identifiable {
    /// "<task>.<n>", e.g. "2.3".
    public var id: String
    public var text: String
    public var done: Bool
    public var started: Int64?
    public var finished: Int64?

    public init(id: String, text: String, done: Bool = false, started: Int64? = nil, finished: Int64? = nil) {
        self.id = id
        self.text = text
        self.done = done
        self.started = started
        self.finished = finished
    }

    /// Started and not done yet.
    public var running: Bool { started != nil && !done }
}

/// A task of the board with its steps in order.
public struct AgentTask: Codable, Sendable, Equatable, Identifiable {
    /// "1", "2"… in the order the tasks were added.
    public var id: String
    public var text: String
    public var done: Bool
    public var items: [TaskItem]
    public var created: Int64

    public init(id: String, text: String, done: Bool = false, items: [TaskItem] = [], created: Int64 = 0) {
        self.id = id
        self.text = text
        self.done = done
        self.items = items
        self.created = created
    }
}

/// The rules of a board: caps, ids, and which step runs. Every change throws
/// `ToolFailure` with words for the model when it cannot be made, and leaves the board as
/// it was.
public struct TaskBoard: Sendable, Equatable {
    public static let maxTasks = 50
    public static let maxItems = 50
    public static let maxCharacters = 300

    public private(set) var tasks: [AgentTask]

    public init(_ tasks: [AgentTask] = []) {
        self.tasks = tasks
    }

    /// Some task is not done yet.
    public var hasOpen: Bool { tasks.contains { !$0.done } }

    /// The step that runs now, if any.
    public var current: TaskItem? { tasks.lazy.flatMap(\.items).first(where: \.running) }

    // MARK: Changes

    /// Add a task with its steps; returns its id. A task with the same words still open is
    /// refused: a model that lost track of its board adds it again.
    @discardableResult
    public mutating func add(_ text: String, items: [String], now: Int64) throws -> String {
        let text = try Self.words(text, "the task")
        guard tasks.count < Self.maxTasks else {
            throw ToolFailure("the board holds at most \(Self.maxTasks) tasks; mark tasks done or edit them")
        }
        if let open = tasks.first(where: { !$0.done && $0.text.lowercased() == text.lowercased() }) {
            throw ToolFailure("task #\(open.id) with these words is already open, nothing was added; "
                + "add steps to it with add_items or look at the board with show")
        }
        let id = String((tasks.compactMap { Int($0.id) }.max() ?? 0) + 1)
        var task = AgentTask(id: id, text: text, created: now)
        try Self.append(items, to: &task)
        tasks.append(task)
        settle(now)
        return id
    }

    /// More steps for a task; a done task opens again.
    public mutating func addItems(_ id: String, _ items: [String], now: Int64) throws {
        guard !items.isEmpty else { throw ToolFailure("add_items needs items") }
        guard let index = task(id) else { throw ToolFailure(Self.missing(id)) }
        var task = tasks[index]
        try Self.append(items, to: &task)
        task.done = false
        tasks[index] = task
        settle(now)
    }

    /// Start the timer of a step out of order.
    public mutating func start(_ id: String, now: Int64) throws {
        guard let (task, item) = item(id) else {
            throw ToolFailure(task(id) == nil ? Self.missing(id) : "#\(Self.key(id)) is a task; start one of its steps")
        }
        if tasks[task].items[item].started == nil { tasks[task].items[item].started = now }
    }

    /// Mark a step done (the next one starts), or a whole task with all its steps.
    public mutating func complete(_ id: String, now: Int64) throws {
        if let index = task(id) {
            for item in tasks[index].items.indices where !tasks[index].items[item].done {
                finish(index, item, now)
            }
            tasks[index].done = true
        } else if let (task, item) = item(id) {
            if !tasks[task].items[item].done { finish(task, item, now) }
        } else {
            throw ToolFailure(Self.missing(id))
        }
        settle(now)
    }

    /// New words for a task or a step.
    public mutating func edit(_ id: String, text: String) throws {
        let text = try Self.words(text, "the new text")
        if let index = task(id) {
            tasks[index].text = text
        } else if let (task, item) = item(id) {
            tasks[task].items[item].text = text
        } else {
            throw ToolFailure(Self.missing(id))
        }
    }

    // MARK: Rules

    private mutating func finish(_ task: Int, _ item: Int, _ now: Int64) {
        tasks[task].items[item].done = true
        tasks[task].items[item].started = tasks[task].items[item].started ?? now
        tasks[task].items[item].finished = now
    }

    /// A task whose steps are all done is done; when no step runs, the first open step of
    /// the first open task starts, so every step has a timer without the agent keeping one.
    private mutating func settle(_ now: Int64) {
        for index in tasks.indices where !tasks[index].items.isEmpty && tasks[index].items.allSatisfy(\.done) {
            tasks[index].done = true
        }
        guard current == nil,
              let task = tasks.firstIndex(where: { !$0.done && $0.items.contains { !$0.done } }),
              let item = tasks[task].items.firstIndex(where: { !$0.done }) else { return }
        tasks[task].items[item].started = now
    }

    private static func append(_ items: [String], to task: inout AgentTask) throws {
        guard task.items.count + items.count <= maxItems else {
            throw ToolFailure("a task holds at most \(maxItems) steps")
        }
        var number = task.items.compactMap { Int($0.id.split(separator: ".").last ?? "") }.max() ?? 0
        for item in items {
            number += 1
            task.items.append(TaskItem(id: "\(task.id).\(number)", text: try words(item, "a step")))
        }
    }

    /// Trimmed, one line, 1...300 characters.
    private static func words(_ text: String, _ what: String) throws -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { throw ToolFailure("\(what) has no words") }
        guard line.count <= maxCharacters else { throw ToolFailure("\(what) is longer than \(maxCharacters) characters") }
        return line
    }

    /// An id as the model may write it: "#2.1" is "2.1".
    private static func key(_ id: String) -> String {
        var id = id.trimmingCharacters(in: .whitespaces)
        if id.hasPrefix("#") { id.removeFirst() }
        return id
    }

    private func task(_ id: String) -> Int? {
        let key = Self.key(id)
        return tasks.firstIndex { $0.id == key }
    }

    private func item(_ id: String) -> (Int, Int)? {
        let key = Self.key(id)
        for task in tasks.indices {
            if let item = tasks[task].items.firstIndex(where: { $0.id == key }) { return (task, item) }
        }
        return nil
    }

    private static func missing(_ id: String) -> String {
        "there is no task or step #\(String(key(id).prefix(16))); look at the board with show"
    }

    // MARK: Text

    /// The board as the model reads it: what is left first, then what is done.
    public var text: String {
        guard !tasks.isEmpty else { return "The board is empty." }
        var text = ""
        for (title, done) in [("To do", false), ("Done", true)] {
            let column = tasks.filter { $0.done == done }
            guard !column.isEmpty else { continue }
            text += "\(title)\n"
            for task in column {
                let finished = task.items.filter(\.done).count
                text += "  \(task.done ? "[x]" : "[ ]") \(task.text) #\(task.id) (\(finished)/\(task.items.count))\n"
                for item in task.items {
                    let mark = item.done ? "[x]" : (item.running ? "[>]" : "[ ]")
                    let took = item.started.flatMap { start in item.finished.map { " took \(max(0, $0 - start) / 1000)s" } } ?? ""
                    text += "      \(mark) \(item.text) #\(item.id)\(took)\n"
                }
            }
        }
        return text
    }
}

extension Array {
    /// nil for an empty array (optional JSON keys are left out).
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
