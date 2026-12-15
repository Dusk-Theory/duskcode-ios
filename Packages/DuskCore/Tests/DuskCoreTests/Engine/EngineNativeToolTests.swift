// Native tools through the engine: reads run at once, writes wait for the user, bad calls
// are answered and the turn goes on.
import Foundation
import Testing
@testable import DuskCore

/// A tool that says back its text; `access` decides whether it waits for the user.
struct EchoTool: AgentTool {
    var name = "echo"
    var access: ToolAccess = .read
    let runs = Counter()

    var description: String { "Say the text back." }
    var schema: ToolSchema { ToolSchema([.init("text", .string(maxBytes: 16), required: true)]) }
    func summary(_ arguments: ToolArguments) -> String { "Echo " + (arguments.string("text") ?? "") }

    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        runs.add()
        guard arguments.string("text") != "fail" else { throw ToolFailure("asked to fail") }
        return ToolOutput(text: "echo: " + (arguments.string("text") ?? ""))
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

private func native(_ id: Int64, _ tool: String, _ arguments: String) -> Command {
    Command(id: id, text: tool, server: endpoint, timeout: 10, tool: tool, arguments: arguments)
}

@Test func aReadToolRunsAtOnceAndLeavesAStep() async throws {
    let echo = EchoTool()
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), echo]))
    try await f.connect()
    f.provider.run { request, handlers in
        guard request.tools.map(\.name) == ["terminal", "echo"] else { throw DuskError("tools not offered") }
        let first = try await handlers.ask(native(1, "echo", #"{"text":"hi"}"#))
        let second = try await handlers.ask(native(2, "echo", #"{"text":"fail"}"#))
        return first + "|" + second
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    #expect(done.messages.last?.content == "echo: hi|Error: asked to fail")
    let steps = done.messages[0].actions
    #expect(steps.map(\.tool) == ["echo", "echo"])
    #expect(steps.map(\.command) == ["Echo hi", "Echo fail"])
    #expect(steps.map(\.report.code) == [0, 1])
    #expect(steps[0].arguments == #"{"text":"hi"}"#)
    #expect(echo.runs.value == 2)
}

@Test func badArgumentsAreAnsweredWithoutRunning() async throws {
    let echo = EchoTool()
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), echo]))
    try await f.connect()
    f.provider.run { _, handlers in
        let unknown = try await handlers.ask(native(1, "echo", #"{"text":"hi","path":"/etc"}"#))
        let long = try await handlers.ask(native(2, "echo", #"{"text":"far more than sixteen bytes"}"#))
        let broken = try await handlers.ask(native(3, "echo", "{"))
        return [unknown, long, broken].joined(separator: "|")
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let answers = try #require(done.messages.last?.content).split(separator: "|")
    #expect(answers.count == 3 && answers.allSatisfy { $0.hasPrefix("Error: ") })
    #expect(answers[0].contains("unknown argument \"path\""))
    #expect(echo.runs.value == 0)
    #expect(done.messages[0].actions.allSatisfy { $0.report.code == 1 && $0.tool == "echo" })
}

@Test func aWriteToolWaitsForTheUser() async throws {
    let echo = EchoTool(access: .write)
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), echo]))
    try await f.connect()
    f.provider.run { _, handlers in
        let allowed = try await handlers.ask(native(7, "echo", #"{"text":"yes"}"#))
        let declined = try await handlers.ask(native(8, "echo", #"{"text":"no"}"#))
        return allowed + "|" + declined
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let first = try await f.command()
    #expect(first.id == 7 && first.tool == "echo" && first.accessClass == .write && first.text == "Echo yes")
    #expect(!first.isTerminal && echo.runs.value == 0)
    // Only the pending native call can be allowed.
    #expect(await code { try await f.engine.execute(.approveTool(id: 99)) } == "dusk.stale")
    _ = try await f.engine.execute(.approveTool(id: 7))
    let second = try await eventually { try await f.refresh().command.flatMap { $0.id == 8 ? $0 : nil } }
    _ = try await f.engine.execute(.toolResult(ToolResult(id: second.id, output: "declined")))
    let done = try await f.idle()
    #expect(done.messages.last?.content == "echo: yes|declined")
    #expect(echo.runs.value == 1)
    #expect(done.messages[0].actions.map(\.output) == ["echo: yes", "declined"])
    #expect(done.messages[0].actions.map(\.tool) == ["echo", "echo"])
}

@Test func aTerminalCallIsStillACommand() async throws {
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), EchoTool()]))
    try await f.connect()
    f.provider.run { _, handlers in try await handlers.ask(call(3, "ls")) }
    _ = try await f.engine.execute(.send(text: "go"))
    let command = try await f.command()
    #expect(command.isTerminal && command.tool == nil && command.accessClass == nil)
    #expect(await code { try await f.engine.execute(.approveTool(id: 3)) } == "dusk.stale")
    _ = try await f.engine.execute(.toolResult(ToolResult(id: 3, output: "files")))
    let done = try await f.idle()
    #expect(done.messages[0].actions.first?.tool == nil && done.messages.last?.content == "files")
}

@Test func switchedOffToolsAreNotOffered() async throws {
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), EchoTool()]))
    try await f.connect { $0.toolsOff = ["terminal"] }
    f.provider.run { request, _ in request.tools.map(\.name).joined(separator: ",") }
    _ = try await f.engine.execute(.send(text: "go"))
    #expect(try await f.idle().messages.last?.content == "echo")
}

@Test func aCallToAToolNotOfferedIsRefusedEvenWithFullAccess() async throws {
    let writes = EchoTool(name: "write_file", access: .write)
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), EchoTool(), writes]))
    try await f.connect { $0.toolsOff = ["terminal", "write_file"] }
    let state = try await f.refresh()
    _ = try await f.engine.execute(.context(chat: state.active, policy: Policy(access: "bypass")))
    f.provider.run { _, handlers in
        let write = try await handlers.ask(native(1, "write_file", #"{"text":"x"}"#))
        let command = try await handlers.ask(call(2, "rm -rf src"))
        let unknown = try await handlers.ask(native(3, "format_disk", "{}"))
        let echo = try await handlers.ask(native(4, "echo", #"{"text":"x"}"#))
        return [write, command, unknown, echo].joined(separator: "|")
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let parts = try #require(done.messages.last?.content).components(separatedBy: "|")
    #expect(parts[0].hasPrefix("Refused by Duskcode: write_file is not one of the tools of this chat."))
    #expect(parts[1].hasPrefix("Refused by Duskcode: terminal is not one of the tools of this chat."))
    #expect(parts[2].hasPrefix("Refused by Duskcode: format_disk is not one of the tools of this chat."))
    #expect(parts[3] == "echo: x")
    #expect(writes.runs.value == 0)
    #expect(done.messages[0].actions.prefix(3).allSatisfy { $0.report.code == 1 })
}
