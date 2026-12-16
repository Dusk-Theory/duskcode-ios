// What the running turn shows: the reply being written, its notes, the call that runs,
// the reasoning's title and the tokens spent.
import Foundation
import Testing
@testable import DuskCore

/// A read tool that waits until the test lets it finish.
private struct SlowRead: AgentTool {
    let gate: Gate
    var name: String { "slow" }
    var access: ToolAccess { .read }
    var description: String { "Wait." }
    var schema: ToolSchema { ToolSchema([CallDescription.field]) }
    func summary(_ arguments: ToolArguments) -> String { "Wait" }
    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        try await gate.wait()
        return ToolOutput(text: "waited")
    }
}

@Test func theReplyBeingWrittenStartsAfreshAtEachCall() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, handlers in
        await handlers.event(.delta("Checking."))
        _ = try await handlers.ask(call(1, "ls", note: "Checking."))
        await handlers.event(.delta("All done.\nIt works."))
        try await gate.wait()
        return "All done.\nIt works."
    }
    _ = try await f.engine.execute(.send(text: "go"))
    _ = try await f.command()
    _ = try await f.engine.submit(ToolResult(id: 1, output: "a b"))
    let writing = try await eventually { () -> Snapshot? in
        let state = try await f.refresh()
        return state.partial.isEmpty ? nil : state
    }
    #expect(writing.partial == "All done.\nIt works.")
    #expect(writing.messages[0].actions.map(\.note) == ["Checking."])
    gate.open()
    let done = try await f.idle()
    #expect(done.messages.map(\.content) == ["go", "All done.\nIt works."])
}

@Test func stopKeepsTheReplyBeingWritten() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, handlers in
        _ = try await handlers.ask(call(1, "ls", note: "Checking."))
        await handlers.event(.delta("half an answer"))
        try await gate.wait()
        return "never"
    }
    _ = try await f.engine.execute(.send(text: "work"))
    _ = try await f.command()
    _ = try await f.engine.submit(ToolResult(id: 1, output: ""))
    _ = try await eventually { try await f.refresh().partial.isEmpty ? nil : true }
    let stopped = try await f.engine.execute(.stop)
    #expect(stopped.messages.map(\.content) == ["work", "half an answer"])
    #expect(stopped.messages[1].detail == "dusk.stopped")
    #expect(stopped.messages[0].actions.map(\.note) == ["Checking."])
}

@Test func aNativeCallIsShownWhileItRuns() async throws {
    let gate = Gate()
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), SlowRead(gate: gate)]))
    try await f.connect()
    f.provider.run { _, handlers in
        try await handlers.ask(Command(id: 1, text: "slow", server: endpoint, timeout: 10, tool: "slow",
                                       arguments: #"{"description":"Wait for it"}"#, description: "Wait for it"))
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let running = try await eventually { try await f.refresh().running }
    #expect(running.tool == "slow" && running.description == "Wait for it" && running.message > 0)
    gate.open()
    let done = try await f.idle()
    #expect(done.running == nil && done.messages[0].actions.map(\.description) == ["Wait for it"])
}

@Test func theReasoningTitleAndTheTokensSpentAreShown() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, handlers in
        await handlers.event(.reasoning("**Reading the"))
        await handlers.event(.reasoning(" layout**\nSome thought\n**Plann"))
        await handlers.event(.meter(input: 1000, output: 200))
        try await gate.wait()
        return "ok"
    }
    var iterator = try await f.updates().makeAsyncIterator()
    _ = try await f.engine.execute(.send(text: "go"))
    var seen: TurnProgress?
    while let update = await iterator.next() {
        guard case let .progress(progress) = update else { break }
        seen = progress
        if progress.spent != nil { break }
    }
    // The second title is not finished yet: the first still stands.
    #expect(seen?.thought == "Reading the layout" && seen?.spent == 1200)
    let state = try await f.refresh()
    #expect(state.thought == "Reading the layout" && state.spent == 1200)
    gate.open()
    let done = try await f.idle()
    #expect(done.thought == nil && done.spent == nil)
}

@Test func theModelIsAskedToNarrateOnlyWhenItHasTools() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, _ in "ok" }
    _ = try await f.engine.execute(.send(text: "one"))
    _ = try await f.idle()
    #expect(f.provider.requests.last?.settings.prompt.contains(Engine.narrationNote) == true)
    try await f.connect { $0.terminalTool = false }
    _ = try await f.engine.execute(.send(text: "two"))
    _ = try await f.idle()
    #expect(f.provider.requests.last?.settings.prompt.contains(Engine.narrationNote) == false)
}
