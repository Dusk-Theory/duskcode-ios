// The running turn: streamed text, subscribers, stopping, failures and the turn's chat.
import Foundation
import Testing
@testable import DuskCore

@Test func streamedTextIsCoalescedAndComplete() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, handlers in
        for index in 0..<300 { await handlers.event(.delta("w\(index) ")) }
        try await gate.wait()
        return (0..<300).map { "w\($0) " }.joined()
    }
    let updates = try await f.updates()
    let chat = try await f.engine.execute(.send(text: "write")).active
    let whole = (0..<300).map { "w\($0) " }.joined()
    var seen = 0
    for await update in updates {
        guard case let .progress(progress) = update else { break }
        seen += 1
        #expect(progress.chat == chat && whole.hasPrefix(progress.partial))
        if progress.partial == whole { gate.open() }
    }
    #expect(seen > 0 && seen < 150)
    #expect(try await f.idle().messages.last?.content == whole)
}

@Test func aSubscriberThatJoinsLateGetsTheCurrentProgress() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        await handlers.event(.delta("so far"))
        await handlers.event(.toolWindow(42))
        return try await handlers.ask(call(5, "ls", note: "so far"))
    }
    _ = try await f.engine.execute(.send(text: "look"))
    let command = try await f.command()
    var iterator = try await f.updates().makeAsyncIterator()
    guard case let .progress(progress) = await iterator.next() else {
        Issue.record("no progress")
        return
    }
    // The text before the call went with it as its note.
    #expect(progress.partial.isEmpty && progress.live == 42 && progress.command == command && command.note == "so far")
    #expect(try await f.refresh().applying(progress).usage.live == 42)
    _ = try await f.engine.submit(ToolResult(id: 5, output: "answer"))
    var end: Snapshot?
    while let update = await iterator.next() {
        if case let .snapshot(snapshot) = update {
            end = snapshot
            break
        }
    }
    #expect(end?.messages.last?.content == "answer")
    #expect(end?.generating == nil)
}

@Test func stopRecordsThePendingCommandWithItsNote() async throws {
    let f = try await Fixture()
    try await f.connect()
    let cancelled = Flag()
    f.provider.run { _, handlers in
        await handlers.event(.delta("half an answer"))
        do {
            return try await handlers.ask(call(7, "sleep 100", note: "half an answer"))
        } catch {
            if error is CancellationError, Task.isCancelled { cancelled.raise() }
            // A provider that goes on after the stop is not listened to any more.
            await handlers.event(.delta(" and more"))
            _ = try? await handlers.ask(call(8, "rm -rf ."))
            throw error
        }
    }
    _ = try await f.engine.execute(.send(text: "work"))
    _ = try await f.command()
    let stopped = try await f.engine.execute(.stop)
    #expect(stopped.generating == nil && stopped.command == nil && stopped.partial.isEmpty && stopped.error == nil)
    #expect(stopped.messages.map(\.content) == ["work"])
    #expect(stopped.messages[0].actions == [ActivityStep(command: "sleep 100", path: "", output: "", stopped: true,
                                                         note: "half an answer")])
    #expect(await code { try await f.engine.submit(ToolResult(id: 7, output: "late")) } == "dusk.finished")
    _ = try await eventually { cancelled.isRaised ? true : nil }
    try await Task.sleep(for: .milliseconds(20))
    let later = try await f.engine.execute(.stop)
    #expect(later.messages == stopped.messages && later.error == nil && later.command == nil)
    // The engine is free for the next turn.
    f.provider.run { _, _ in "second" }
    _ = try await f.engine.execute(.send(text: "again"))
    #expect(try await f.idle().messages.last?.content == "second")
}

@Test func stopWithoutTextStoresNothing() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, _ in
        try await gate.wait()
        return "never"
    }
    _ = try await f.engine.execute(.send(text: "work"))
    let stopped = try await f.engine.execute(.stop)
    #expect(stopped.messages.map(\.content) == ["work"] && stopped.messages[0].actions.isEmpty)
    #expect(try await f.engine.execute(.stop).messages.count == 1)
}

/// Send now, as the original's: the running turn stops with its partial answer kept and the
/// message is answered at once, in one request, so the engine is never seen idle between.
@Test func sendNowInterruptsTheTurnAndAnswersAtOnce() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, handlers in
        await handlers.event(.delta("partial"))
        try await gate.wait()
        return "never"
    }
    let chat = try await f.engine.execute(.send(text: "first")).active
    _ = try await eventually { try await f.refresh().partial == "partial" ? true : nil }
    let second = Gate()
    f.provider.run { _, _ in
        try await second.wait()
        return "second"
    }
    let now = try await f.engine.execute(.sendNow(text: " now ", attachments: []))
    #expect(now.generating == chat)
    #expect(now.messages.map(\.content) == ["first", "partial", "now"])
    #expect(now.messages[1].detail == DuskError.stopped.code)
    second.open()
    #expect(try await f.idle().messages.map(\.content) == ["first", "partial", "now", "second"])
}

/// With nothing running, send now is a plain send.
@Test func sendNowWhileIdleSends() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, _ in "answer" }
    _ = try await f.engine.execute(.sendNow(text: "hello", attachments: []))
    #expect(try await f.idle().messages.map(\.content) == ["hello", "answer"])
    #expect(await code { try await f.engine.execute(.sendNow(text: "  ", attachments: [])) } == "dusk.empty_message")
}

@Test func oneTurnContinuesWhileTheUserSwitchesChats() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        await handlers.event(.delta("thinking"))
        let output = try await handlers.ask(call(3, "make", note: "thinking"))
        await handlers.event(.toolWindow(9))
        return "built: \(output)"
    }
    let first = try await f.engine.execute(.send(text: "build it")).active
    let command = try await f.command()
    let watching = try await f.refresh()
    #expect(watching.partial.isEmpty && watching.command?.note == "thinking" && watching.generating == first)

    let other = try await f.engine.execute(.new)
    #expect(other.active != first && other.generating == first)
    #expect(other.partial.isEmpty && other.usage.live == 0 && other.messages.isEmpty)
    #expect(other.command == command)
    // Only one request runs at a time; only the turn's own chat keeps its project meanwhile.
    #expect(await code { try await f.engine.execute(.send(text: "me too")) } == "dusk.busy")
    #expect(try f.store.history(other.active).isEmpty)
    let project = Project(id: 0, name: "P", path: "p", note: "")
    #expect(await code { try await f.engine.execute(.saveProject(chat: first, project: project)) } == "dusk.busy")
    #expect(await code { try await f.engine.execute(.attach(chat: first, project: nil)) } == "dusk.busy")
    #expect(try await f.engine.execute(.saveProject(chat: other.active, project: project)).project?.name == "P")
    #expect(try await f.engine.execute(.attach(chat: other.active, project: nil)).project == nil)
    #expect(try await f.engine.execute(.forgetProject(id: 1)).projects.isEmpty)
    #expect(await code { try await f.engine.summarize(chat: other.active, endpoint: endpoint, model: "test") } == "dusk.stale")
    #expect(try await f.engine.execute(.rename(text: "Elsewhere")).chats.contains { $0.title == "Elsewhere" })

    // The command is answered from the other chat; the receipt names the chat it belongs to.
    let receipt = try await f.engine.submit(ToolResult(id: 3, output: "ok"))
    #expect(receipt.chat == first)
    #expect(try await f.refresh().applying(receipt).messages.isEmpty)
    let done = try await f.idle()
    #expect(done.active == other.active && done.messages.isEmpty)
    let back = try await f.engine.execute(.select(id: first))
    #expect(back.messages.map(\.content) == ["build it", "built: ok"])
    #expect(back.messages[0].actions.count == 1)
}

@Test func deletingTheChatAbandonsItsTurn() async throws {
    let f = try await Fixture()
    try await f.connect()
    let cancelled = Flag()
    f.provider.run { _, handlers in
        await handlers.event(.delta("lost"))
        do {
            return try await handlers.ask(call(4, "ls"))
        } catch {
            cancelled.raise()
            throw error
        }
    }
    let first = try await f.engine.execute(.send(text: "one")).active
    _ = try await f.command()
    // Deleting another chat leaves the turn alone.
    let other = try await f.engine.execute(.new).active
    #expect(try await f.engine.execute(.delete).generating == first)
    #expect(cancelled.isRaised == false)
    let deleted = try await f.engine.execute(.delete)
    #expect(deleted.generating == nil && deleted.command == nil && deleted.messages.isEmpty)
    #expect(deleted.active != first && deleted.active != other)
    _ = try await eventually { cancelled.isRaised ? true : nil }
    #expect(try await f.refresh().error == nil)
    #expect(try f.store.history(first).isEmpty)
}

@Test func aFailedTurnIsReportedOnce() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        await handlers.event(.delta("partial text"))
        throw DuskError.status(401)
    }
    // Nobody listens: the next request brings the diagnostic.
    _ = try await f.engine.execute(.send(text: "one"))
    let failed = try await eventually {
        let state = try await f.refresh()
        return state.generating == nil ? state : nil
    }
    #expect(failed.error == "dusk.status:401")
    #expect(failed.messages.map(\.content) == ["one"])
    #expect(try await f.refresh().error == nil)

    // Somebody listens: the update brings it, and no request repeats it.
    struct Plain: LocalizedError { var errorDescription: String? { "The model is overloaded" } }
    f.provider.run { _, _ in throw Plain() }
    var iterator = try await f.updates().makeAsyncIterator()
    _ = try await f.engine.execute(.send(text: "two"))
    var end: Snapshot?
    while let update = await iterator.next() {
        if case let .snapshot(snapshot) = update {
            end = snapshot
            break
        }
    }
    #expect(end?.error == "The model is overloaded")
    #expect(end?.generating == nil && end?.messages.count == 2)
    #expect(try await f.refresh().error == nil)

    // A request that fails does not swallow the diagnostic.
    iterator = AsyncStream<EngineUpdate> { $0.finish() }.makeAsyncIterator()
    _ = try await eventually { await f.engine.subscriberCount == 0 ? true : nil }
    f.provider.run { _, _ in throw CancellationError() }
    _ = try await f.engine.execute(.send(text: "three"))
    _ = try await eventually { try f.store.history(1).count == 3 && f.provider.requests.count == 3 ? true : nil }
    try await Task.sleep(for: .milliseconds(20))
    #expect(await code { try await f.engine.execute(.select(id: 99)) } == "dusk.missing_chat")
    #expect(try await f.refresh().error == "dusk.interrupted")
}

@Test func anEngineThatGoesAwayEndsItsTurnAndItsStreams() async throws {
    let cancelled = Flag()
    var fixture: Fixture? = try await Fixture()
    try await fixture?.connect()
    fixture?.provider.run { _, handlers in
        do {
            return try await handlers.ask(call(1, "ls"))
        } catch {
            cancelled.raise()
            throw error
        }
    }
    let updates = try #require(try await fixture?.updates())
    _ = try await fixture?.engine.execute(.send(text: "go"))
    _ = try await fixture?.command()
    fixture = nil
    for await _ in updates {}
    _ = try await eventually { cancelled.isRaised ? true : nil }
}
