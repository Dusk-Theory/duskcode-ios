// Tool calls through the engine: commands, results and receipts (native/src/app.rs and, at
// the engine level, the agent loop pinned by native/src/provider/tests.rs).
import Foundation
import Testing
@testable import DuskCore

@Test func incrementalReceiptStaysLocalAndStaleResultsAreRejected() async throws {
    let f = try await Fixture()
    try await f.connect()
    let chat = try await f.engine.execute(.saveProject(
        chat: 1, project: Project(id: 0, name: "Demo", path: "demo", termux: true, note: ""))).active
    f.provider.run { _, handlers in
        let output = try await handlers.ask(call(12, "sample", step: 2, position: 2, batch: 2))
        guard output == "approved output" else { throw DuskError("wrong output") }
        await handlers.event(.meter(input: 100, output: 8))
        await handlers.event(.meter(input: 180, output: 15))
        return "done"
    }
    let message = try #require(try await f.engine.execute(.send(text: "task")).messages.first).id
    let command = try await f.command()
    #expect(command.message == message)
    #expect(command.root == "demo")
    #expect(command.step == 2 && command.position == 2 && command.batch == 2)
    #expect(await code { try await f.engine.submit(ToolResult(id: 11, output: "wrong")) } == "dusk.stale")
    let report = Report(elapsed: 20, code: 0, changes: f.engine.diff(before: [:], after: ["app.txt": "private diff"], partial: false))
    let receipt = try await f.engine.submit(ToolResult(id: 12, output: "approved output", report: report, incremental: true))
    #expect(receipt.chat == chat && receipt.message == message)
    #expect(receipt.live == 3)
    #expect(receipt.action.report.changes?.files.first?.path == "app.txt")
    #expect(receipt.action == ActivityStep(command: "sample", termux: true, path: "demo", output: "approved output",
                                           stopped: false, report: report))
    #expect(await code { try await f.engine.submit(ToolResult(id: 12, output: "duplicate")) } != nil)
    let saved = try await f.idle()
    #expect(saved.messages[0].actions == [receipt.action])
    #expect(saved.messages[1].content == "done")
    #expect(saved.messages[1].detail == "dusk.meter:280:23:test")
    #expect(saved.messages[1].elapsed != nil)
    #expect(saved.command == nil && saved.error == nil && saved.usage.live == 0)
    #expect(await code { try await f.engine.submit(ToolResult(id: 12, output: "late")) } == "dusk.finished")
}

@Test func requestWaitsForReviewAndResumesWithToolResult() async throws {
    let f = try await Fixture(stats: true)
    try await f.connect()
    f.provider.run { request, handlers in
        guard request.settings.terminalTool, request.key == "private-test-key" else { throw DuskError("bad request") }
        let output = try await handlers.ask(call(1, "pwd"))
        guard output == "reviewed" else { throw DuskError("bad output") }
        await handlers.event(.delta("Готово"))
        return "Готово"
    }
    let started = try await f.engine.execute(.send(text: "  где я?  "))
    #expect(started.generating == started.active)
    #expect(started.messages.map(\.content) == ["где я?"])
    #expect(started.chats.first?.title == "где я?")
    let command = try await f.command()
    #expect(command.text == "pwd" && command.root == "" && command.message == started.messages[0].id)
    // Nobody answers: the turn waits for as long as it takes, whatever the command budget.
    try await Task.sleep(for: .milliseconds(30))
    let waiting = try await f.refresh()
    #expect(waiting.generating == waiting.active && waiting.command == command && waiting.elapsed > 0)
    let answered = try await f.engine.execute(.toolResult(ToolResult(id: command.id, output: "reviewed")))
    #expect(answered.command == nil)
    #expect(answered.messages[0].actions.map(\.output) == ["reviewed"])
    let done = try await f.idle()
    #expect(done.messages.map(\.content) == ["где я?", "Готово"])
    #expect(done.messages[1].detail == "dusk.stats:6:2:test")
    #expect(done.partial.isEmpty && done.elapsed == 0)
    let request = try #require(f.provider.requests.first)
    #expect(request.history == [Message(role: "user", content: "где я?", id: started.messages[0].id)])
    #expect(request.trimAt == 85)
}

@Test(.timeLimit(.minutes(1))) func twoHundredRoundsOfOrderedBatches() async throws {
    let rounds = 200
    let f = try await Fixture()
    try await f.connect { $0.steps = 0 }
    f.provider.run { _, handlers in
        var step: Int64 = 0
        for round in 1...rounds {
            for position in 1...2 {
                step += 1
                let output = try await handlers.ask(call(1000 + step, "cmd-\(step)", step: step, position: position, batch: 2))
                guard output == "done-\(step)" else { throw DuskError("out of order") }
            }
            if round % 50 == 0 { await handlers.event(.toolWindow(10)) }
        }
        return "finished"
    }
    let updates = try await f.updates()
    var state = try await f.engine.execute(.send(text: "go"))
    var count: Int64 = 0
    var trims = 0
    var last = 0
    loop: for await update in updates {
        switch update {
        case let .progress(progress):
            if progress.live < last { trims += 1 }
            last = progress.live
            state = state.applying(progress)
            guard let command = progress.command, command.id == 1001 + count else { continue }
            count += 1
            #expect(command.text == "cmd-\(count)" && command.step == count && command.batch == 2)
            #expect(command.position == 1 + Int(count - 1) % 2)
            let receipt = try await f.engine.submit(ToolResult(id: command.id, output: "done-\(count)", incremental: true))
            #expect(receipt.live == last + 2)
            last = receipt.live
            state = state.applying(receipt)
        case let .snapshot(snapshot):
            #expect(state.messages[0].actions == snapshot.messages[0].actions)
            state = snapshot
            break loop
        }
    }
    #expect(count == Int64(2 * rounds))
    #expect(trims == rounds / 50)
    #expect(state.generating == nil && state.error == nil && state.usage.live == 0)
    #expect(state.messages[0].actions.map(\.command) == (1...2 * rounds).map { "cmd-\($0)" })
    #expect(state.messages.last?.content == "finished")
}
