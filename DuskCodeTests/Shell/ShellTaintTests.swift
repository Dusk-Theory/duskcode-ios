// The taint of the built-in shell: set once, by the first cause, and never cleared.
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

    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var causes: [ShellTaint.Cause] = []
        func add(_ cause: ShellTaint.Cause) { lock.withLock { causes.append(cause) } }
        var all: [ShellTaint.Cause] { lock.withLock { causes } }
    }
}
