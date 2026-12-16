// The taint of the built-in shell: set once, by the first cause, and never cleared; and the
// watchdog of a run that ignores its stop.
import Foundation
import Testing
@testable import DuskCode

@Suite struct ShellTaintTests {
    @Test func firstCauseWinsAndIsReportedOnce() {
        let reports = Reports()
        let taint = ShellTaint { reports.add($0) }
        #expect(taint.cause == nil)
        taint.taint(.outputAbandoned)
        taint.taint(.pythonAbandoned)
        #expect(taint.cause == .outputAbandoned)
        #expect(reports.all == [.outputAbandoned])
    }

    /// ShellRun's watchdog: only a run that is still going `stuckAfter` its stop is stuck,
    /// and it is reported once. One that ends in time, or that nobody stopped, is not.
    @Test func onlyARunStillGoingAfterItsStopIsStuck() async throws {
        let stuck = Counter(), ended = Counter(), unstopped = Counter()
        let first = ShellRun(limit: 100, stuckAfter: .milliseconds(50), onStuck: { _ in stuck.add() })
        first.begin()
        first.stop(.timeout)
        first.stop(.cancelled)
        let second = ShellRun(limit: 100, stuckAfter: .milliseconds(50), onStuck: { _ in ended.add() })
        second.begin()
        second.stop(.cancelled)
        second.end()
        let third = ShellRun(limit: 100, stuckAfter: .milliseconds(50), onStuck: { _ in unstopped.add() })
        third.begin()
        third.interrupt()
        // Wait for the report rather than for a fixed time: a loaded machine fires late.
        for _ in 0..<100 where stuck.value == 0 { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(stuck.value == 1)
        #expect(ended.value == 0)
        #expect(unstopped.value == 0, "Ctrl-C may leave a REPL running")
        first.end()
        third.end()
    }

    /// The command returned but closing its streams hangs (a cancelled thread holds their
    /// lock): the kills stop, the watchdog still reports the run until `end`.
    @Test func aRunWhoseStreamsDoNotCloseIsStillStuck() async throws {
        let stuck = Counter(), kills = Counter()
        let run = ShellRun(limit: 100, kill: { kills.add() }, stuckAfter: .milliseconds(300), onStuck: { _ in stuck.add() })
        run.begin()
        run.stop(.timeout)
        for _ in 0..<100 where kills.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
        run.commandReturned()
        let killed = kills.value
        for _ in 0..<100 where stuck.value == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(stuck.value == 1)
        #expect(kills.value <= killed + 1, "no kills once the command returned")
        run.end()
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var causes: [ShellTaint.Cause] = []
        func add(_ cause: ShellTaint.Cause) { lock.withLock { causes.append(cause) } }
        var all: [ShellTaint.Cause] { lock.withLock { causes } }
    }
}
