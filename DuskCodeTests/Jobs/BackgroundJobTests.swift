// Background jobs in the real built-in shell: a job runs beside foreground commands, a stop
// reaches only its own line, output is capped per stream, and a running foreground command
// can be sent to the background.
import DuskCore
import Foundation
import Testing
@testable import DuskCode

@Suite(.serialized)
struct BackgroundJobTests {
    private let shell = IOSSystemShell()

    @MainActor
    @Test func aJobRunsBesideAForegroundCommand() async throws {
        let book = JobBook()
        let runner = JobRunner(book: book, terminal: Terminal(shell: shell, diff: { _, _, _ in Changes(files: [], partial: false) }))
        let command = Command(id: 1, text: "sleep 2; echo done", server: "", timeout: 30, background: true, name: "Wait a bit")
        let started = runner.start(command, chat: 1)
        let id = try #require(started.split(separator: "=").last.map(String.init))
        #expect(started == "background job started: job_id=\(id)")
        #expect(try book.job(chat: 1, id: id).name == "Wait a bit")

        let before = Date()
        let foreground = try await shell.run(ShellRequest(command: "echo fg", cwd: nil, timeout: 30))
        #expect(foreground.stdout == "fg\n" && foreground.code == 0, "\(foreground.text)")
        #expect(Date().timeIntervalSince(before) < 1.5, "the foreground command waited for the job")
        #expect(try book.job(chat: 1, id: id).running)

        let job = try await finished(book, id)
        #expect(job.status == .completed)
        #expect(job.output == "exit code: 0\nstdout:\ndone\n")
        #expect(book.take(chat: 1) == ["[background job \(id) \"Wait a bit\" finished: completed]\n\(job.output)"])
    }

    @Test func cancelStopsTheJobAndNotTheForegroundLine() async throws {
        let book = JobBook()
        let id = try start(book, "sleep 30; echo late")
        let foreground = Task { try await shell.run(ShellRequest(command: "sleep 1; echo fg", cwd: nil, timeout: 30)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try book.cancel(chat: 1, id: id) == "cancellation requested for job \(id)")
        let job = try await finished(book, id, within: 6)
        #expect(job.status == .cancelled && !job.output.contains("late"), "\(job.output)")
        let output = try await foreground.value
        #expect(output.stdout == "fg\n" && output.code == 0, "\(output.text)")
    }

    @Test func aJobOutOfTimeEndsTimedOut() async throws {
        let book = JobBook()
        let id = try start(book, "echo begun; sleep 30", timeout: 1)
        let job = try await finished(book, id, within: 8)
        #expect(job.status == .timedOut)
        #expect(job.output == "exit code: none (stopped)\nstdout:\nbegun\n")
    }

    @Test func outputKeepsHeadAndTailOfEachStream() async throws {
        let book = JobBook()
        let id = try start(book, """
            awk 'BEGIN { for (i = 0; i < 20000; i++) print "out " i }'; \
            awk 'BEGIN { for (i = 0; i < 20000; i++) print "err " i }' >&2
            """)
        let job = try await finished(book, id, within: 30)
        #expect(job.status == .completed)
        let parts = job.output.components(separatedBy: "\nstderr:\n")
        let (stdout, stderr) = (try #require(parts.first), try #require(parts.last))
        #expect(stdout.hasPrefix("exit code: 0\nstdout:\nout 0\n") && stdout.hasSuffix("out 19999\n"))
        #expect(stderr.hasPrefix("err 0\n") && stderr.hasSuffix("err 19999\n"))
        #expect(stdout.contains(" bytes cut]\n") && stderr.contains(" bytes cut]\n"))
        #expect(stderr.utf8.count <= JobStream.head + JobStream.tail + 40)
    }

    @Test func aForegroundCommandGoesToTheBackground() async throws {
        let book = JobBook()
        let foreground = Task { try await shell.run(ShellRequest(command: "echo first; sleep 2; echo moved", cwd: nil, timeout: 30)) }
        let line = try await eventuallyDetached()
        let id = try book.start(chat: 1, name: "", command: "echo first; sleep 2; echo moved") { id in
            line.adopt(output: { book.feed(id, $0, stderr: $1) }, done: { book.finish(id, $0) })
            return JobBook.Control { line.cancel() }
        }
        await #expect(throws: ShellDetached.self) { try await foreground.value }
        // The queue is free at once: the next command does not wait for the moved one.
        let next = try await shell.run(ShellRequest(command: "echo next", cwd: nil, timeout: 30))
        #expect(next.stdout == "next\n")
        #expect(try book.job(chat: 1, id: id).running)
        let job = try await finished(book, id)
        #expect(job.status == .completed && job.output == "exit code: 0\nstdout:\nfirst\nmoved\n", "\(job.output)")
    }

    // MARK: Helpers

    private func start(_ book: JobBook, _ command: String, timeout: Int = 30) throws -> String {
        try book.start(chat: 1, name: "", command: command) { [shell] id in
            let line = try shell.background(ShellRequest(command: command, cwd: nil, timeout: timeout))
            line.adopt(output: { book.feed(id, $0, stderr: $1) }, done: { book.finish(id, $0) })
            return JobBook.Control { line.cancel() }
        }
    }

    /// The foreground line, sent to the background once it has started.
    private func eventuallyDetached() async throws -> any BackgroundLine {
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(50))
            if let line = shell.detach() { return line }
        }
        throw ShellFailure(message: "nothing to send to the background")
    }

    private func finished(_ book: JobBook, _ id: String, within seconds: Double = 10) async throws -> JobRecord {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let job = try book.job(chat: 1, id: id)
            if !job.running { return job }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ShellFailure(message: "job \(id) still runs after \(seconds) s")
    }
}
