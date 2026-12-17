// The job book: limits, history, messages, cancelling, the file and the `jobs` tool
// (the original's runtime/jobs/manager.rs and tools/console/jobs.rs).
import Foundation
import Testing
@testable import DuskCore

private func idle(_ id: String) -> JobBook.Control { JobBook.Control(cancel: {}) }

@Test func aJobRunsUntilItsCommandEndsAndLeavesOneMessage() throws {
    let book = JobBook()
    let id = try book.start(chat: 1, name: "Run tests", command: "make test", launch: idle)
    #expect(book.jobs(chat: 1).map(\.status) == [.running] && book.running == 1)
    book.feed(id, Data("ok\n".utf8))
    book.feed(id, Data("warn".utf8), stderr: true)
    #expect(try book.printed(chat: 1, id: id) == "stdout:\nok\n\nstderr:\nwarn")
    book.finish(id, .exited(0))
    book.finish(id, .exited(1))
    let job = try book.job(chat: 1, id: id)
    #expect(job.status == .completed && job.output == "exit code: 0\nstdout:\nok\n\nstderr:\nwarn" && job.finished != nil)
    #expect(book.waiting == [1])
    #expect(book.take(chat: 1) == ["[background job \(id) \"Run tests\" finished: completed]\n\(job.output)"])
    #expect(book.take(chat: 1).isEmpty && book.waiting.isEmpty)
}

@Test func limitsAreThoseOfTheOriginal() throws {
    let book = JobBook()
    for _ in 0..<JobBook.maxRunningPerChat { _ = try book.start(chat: 1, name: "", command: "sleep 9", launch: idle) }
    #expect(book.refusal(chat: 1) == "at most 8 background jobs may run in this chat")
    #expect(throws: ToolFailure("at most 8 background jobs may run in this chat")) {
        try book.start(chat: 1, name: "", command: "x", launch: idle)
    }
    for chat in 2...8 {
        for _ in 0..<JobBook.maxRunningPerChat { _ = try book.start(chat: Int64(chat), name: "", command: "x", launch: idle) }
    }
    #expect(book.refusal(chat: 9) == "at most 64 background jobs may run")
    let big = String(repeating: "x", count: JobBook.maxCommandBytes + 1)
    #expect(throws: ToolFailure("background command exceeds 16 KiB")) {
        try JobBook().start(chat: 1, name: "", command: big, launch: idle)
    }
}

@Test func aLaunchThatFailsLeavesNothing() throws {
    let book = JobBook()
    #expect(throws: ToolFailure("no shell")) {
        try book.start(chat: 1, name: "x", command: "y") { _ in throw ToolFailure("no shell") }
    }
    #expect(book.jobs(chat: 1).isEmpty && book.running == 0)
}

@Test func anUnnamedJobIsNamedFromItsCommand() throws {
    let book = JobBook()
    let id = try book.start(chat: 1, name: "", command: "swift build -c release", launch: idle)
    #expect(try book.job(chat: 1, id: id).name == "swift build -c release")
}

@Test func cancelAsksTheCommandToStopOnlyInItsOwnChat() throws {
    let book = JobBook()
    let stopped = Flag()
    let id = try book.start(chat: 1, name: "Serve", command: "serve") { _ in JobBook.Control { stopped.raise() } }
    #expect(throws: ToolFailure("no background job \(id) in this chat")) { try book.cancel(chat: 2, id: id) }
    #expect(!stopped.isRaised)
    #expect(try book.cancel(chat: 1, id: id) == "cancellation requested for job \(id)")
    #expect(stopped.isRaised)
    book.finish(id, .cancelled)
    #expect(try book.cancel(chat: 1, id: id) == "job \(id) is already finished")
    #expect(try book.job(chat: 1, id: id).status == .cancelled)
}

@Test func finishedHistoryIsBoundedPerChat() throws {
    let book = JobBook()
    var ids: [String] = []
    for n in 0..<(JobBook.keptPerChat + 3) {
        let id = try book.start(chat: 1, name: "", command: "job \(n)", launch: idle)
        book.finish(id, .exited(0))
        ids.append(id)
    }
    let kept = book.jobs(chat: 1).map(\.id)
    #expect(kept.count == JobBook.keptPerChat)
    #expect(kept == Array(ids.suffix(JobBook.keptPerChat)))
}

@Test func runningJobsAreNeverPrunedAndDeletingAChatStopsItsJobs() throws {
    let book = JobBook()
    let stopped = Flag()
    let first = try book.start(chat: 1, name: "", command: "long") { _ in JobBook.Control { stopped.raise() } }
    for n in 0..<JobBook.keptPerChat {
        book.finish(try book.start(chat: 1, name: "", command: "\(n)", launch: idle), .exited(0))
    }
    #expect(book.jobs(chat: 1).contains { $0.id == first })
    book.forget(chat: 1)
    #expect(stopped.isRaised && book.jobs(chat: 1).isEmpty)
    book.finish(first, .cancelled)
    #expect(book.waiting.isEmpty)
}

@Test func jobsRunningWhenTheAppStoppedAreInterruptedOnce() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "jobs-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "jobs.json")
    let book = JobBook(file: file)
    let running = try book.start(chat: 1, name: "Deploy", command: "deploy", launch: idle)
    let done = try book.start(chat: 1, name: "", command: "ls", launch: idle)
    book.finish(done, .exited(0))
    _ = book.take(chat: 1)
    _ = try book.start(chat: -1, name: "", command: "temporary", launch: idle)

    let next = JobBook(file: file)
    #expect(next.jobs(chat: -1).isEmpty)
    let job = try next.job(chat: 1, id: running)
    #expect(job.status == .interrupted && job.output == JobReport.interrupted)
    #expect(try next.job(chat: 1, id: done).status == .completed)
    #expect(next.take(chat: 1) == [JobReport.message(job: running, name: "Deploy", status: .interrupted,
                                                      output: JobReport.interrupted)])
    #expect(JobBook(file: file).waiting.isEmpty)
}

@Test func theJobsToolListsShowsAndCancels() async throws {
    let book = JobBook()
    let context = ToolContext(chat: 1, differ: NoDiffer(), jobs: book)
    func run(_ json: String) async throws -> String {
        try await JobsTool().run(try ToolCall.parse(json, for: JobsTool()).arguments, context: context).text
    }
    #expect(try await run(#"{"action":"list"}"#) == "no background jobs")
    let id = try book.start(chat: 1, name: "Run tests", command: "make test", launch: idle)
    #expect(try await run(#"{"action":"list"}"#) == "\(id): running - Run tests - make test")
    await #expect(throws: ToolFailure("list does not accept job_id")) { try await run(#"{"action":"list","job_id":"x"}"#) }
    await #expect(throws: ToolFailure("job_id is required")) { try await run(#"{"action":"status"}"#) }
    #expect(try await run(#"{"action":"status","job_id":"\#(id)"}"#) == "\(id): running")
    #expect(try await run(#"{"action":"output","job_id":"\#(id)"}"#) == "job \(id): running\nstdout:\n\nstderr:\n")
    #expect(try await run(#"{"action":"cancel","job_id":"\#(id)"}"#) == "cancellation requested for job \(id)")
    book.finish(id, .exited(3))
    #expect(try await run(#"{"action":"output","job_id":"\#(id)"}"#) == "job \(id): failed\nexit code: 3")
    await #expect(throws: ToolFailure("no background job nope in this chat")) {
        try await run(#"{"action":"status","job_id":"nope"}"#)
    }
}
