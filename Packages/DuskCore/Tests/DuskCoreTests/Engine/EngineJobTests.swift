// Background jobs and the turns: the checks before a background command shows, the result
// joining the running turn at a tool boundary, and the turn of its own after (the original's
// thread/run/job.rs and the mailboxes of runtime/jobs).
import Foundation
import Testing
@testable import DuskCore

private func background(_ id: Int64, _ text: String, name: String?) -> Command {
    Command(id: id, text: text, server: endpoint, timeout: 10, step: 1, position: 1, batch: 1, background: true, name: name)
}

@Test func aBackgroundCommandNeedsAGoodNameBeforeItShows() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        let missing = try await handlers.ask(background(1, "make", name: nil))
        let quoted = try await handlers.ask(background(2, "make", name: "a \"b\""))
        return [missing, quoted].joined(separator: "|")
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let state = try await f.idle()
    #expect(state.messages.last?.content == "Error: \(JobName.required)|Error: name must be one line without quotes")
    #expect(state.messages[0].actions.map(\.report.code) == [1, 1])
}

@Test func aBackgroundCommandShowsWithItsNameTidied() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in try await handlers.ask(background(1, "make", name: "  Build  it ")) }
    _ = try await f.engine.execute(.send(text: "go"))
    let command = try await f.command()
    #expect(command.background && command.name == "Build it")
    _ = try await f.engine.submit(ToolResult(id: 1, output: "background job started: job_id=x"))
    #expect(try await f.idle().messages.last?.content == "background job started: job_id=x")
}

@Test func aFullChatRefusesABackgroundCommand() async throws {
    let book = JobBook()
    let f = try await Fixture(jobs: book)
    try await f.connect()
    for _ in 0..<JobBook.maxRunningPerChat { _ = try book.start(chat: 1, name: "", command: "x") { _ in .init(cancel: {}) } }
    f.provider.run { _, handlers in try await handlers.ask(background(1, "make", name: "Build it")) }
    _ = try await f.engine.execute(.send(text: "go"))
    #expect(try await f.idle().messages.last?.content == "Error: at most 8 background jobs may run in this chat")
}

@Test func aResultJoinsTheRunningTurnAtTheNextToolBoundary() async throws {
    let book = JobBook()
    let f = try await Fixture(jobs: book)
    try await f.connect()
    f.provider.run { _, handlers in
        _ = try await handlers.ask(background(1, "sleep 2; echo done", name: "Wait a bit"))
        let early = await handlers.inbox()
        _ = try await handlers.ask(call(2, "ls"))
        let late = await handlers.inbox()
        return "\(early.count) \(late.count) \(late.first ?? "")"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let first = try await f.command()
    let id = try book.start(chat: 1, name: first.name ?? "", command: first.text) { _ in .init(cancel: {}) }
    _ = try await f.engine.submit(ToolResult(id: 1, output: "background job started: job_id=\(id)"))
    _ = try await eventually { try await f.refresh().command?.id == 2 ? true : nil }
    book.feed(id, Data("done\n".utf8))
    book.finish(id, .exited(0))
    _ = try await f.engine.submit(ToolResult(id: 2, output: "a.txt"))
    let state = try await f.idle()
    let message = "[background job \(id) \"Wait a bit\" finished: completed]\nexit code: 0\nstdout:\ndone\n"
    #expect(state.messages.map(\.role) == ["user", Message.job, "assistant"])
    #expect(state.messages[1].content == message)
    #expect(state.messages[2].content == "0 1 \(message)")
    #expect(state.jobs?.map(\.status) == [.completed])
    // Taken once: no turn of its own follows.
    try await Task.sleep(for: .milliseconds(30))
    #expect(f.provider.requests.count == 1)
}

@Test func aResultAfterTheTurnStartsATurnOfItsOwn() async throws {
    let book = JobBook()
    let f = try await Fixture(jobs: book)
    try await f.connect()
    f.provider.run { _, _ in "started" }
    _ = try await f.engine.execute(.send(text: "go"))
    _ = try await f.idle()
    let id = try book.start(chat: 1, name: "Run tests", command: "make test") { _ in .init(cancel: {}) }
    #expect(try await f.refresh().jobs?.first?.running == true)
    f.provider.run { request, _ in
        guard request.history.last?.role == Message.job else { throw DuskError("not a job turn") }
        return "tests failed, fixing"
    }
    book.finish(id, .exited(1))
    let state = try await eventually {
        let state = try await f.refresh()
        return state.generating == nil && state.messages.count == 4 ? state : nil
    }
    #expect(state.messages.map(\.role) == ["user", "assistant", Message.job, "assistant"])
    #expect(state.messages[3].content == "tests failed, fixing" && state.error == nil)
    #expect(OpenAIChatWire().body(state.settings, [state.messages[2]], [:], tools: [])["messages"]
        .flatMap { ($0 as? [[String: Any]])?.last?["role"] as? String } == "user")
}

@Test func stoppingATurnLeavesItsJobsAndAResultWaitsForAProvider() async throws {
    let book = JobBook()
    let f = try await Fixture(jobs: book)
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, _ in try await gate.wait(); return "late" }
    _ = try await f.engine.execute(.send(text: "go"))
    let id = try book.start(chat: 1, name: "Serve", command: "serve") { _ in .init(cancel: {}) }
    _ = try await f.engine.execute(.stop)
    _ = try await f.idle()
    #expect(try book.job(chat: 1, id: id).running)

    _ = try await f.engine.execute(.configure(settings: Settings(), remote: false, key: nil))
    book.finish(id, .exited(0))
    try await Task.sleep(for: .milliseconds(30))
    #expect(book.waiting == [1] && f.provider.requests.count == 1)
    f.provider.run { _, _ in "seen" }
    try await f.connect()
    let state = try await eventually {
        let state = try await f.refresh()
        return state.messages.last?.content == "seen" ? state : nil
    }
    #expect(state.messages.contains { $0.role == Message.job })
}

@Test func cancelJobStopsAJobOfTheActiveChat() async throws {
    let book = JobBook()
    let f = try await Fixture(jobs: book)
    let stopped = Flag()
    let id = try book.start(chat: 1, name: "Serve", command: "serve") { _ in .init { stopped.raise() } }
    #expect(await code { try await f.engine.execute(.cancelJob(id: "nope")) } == "dusk.stale")
    _ = try await f.engine.execute(.cancelJob(id: id))
    #expect(stopped.isRaised)
    #expect(f.engine.jobOutput(chat: 1, id: id) == "stdout:\n\nstderr:\n")
    #expect(f.engine.jobOutput(chat: 2, id: id) == nil)
}
