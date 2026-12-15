// The before/after inventory of the project folder behind the Changes report.
import DuskCore
import DuskShell
import Foundation

extension Terminal {
    /// Run `action` between two inventories of the project and attach their difference to
    /// the report. Without a project the action runs alone.
    func tracked(root: String, termux: Bool, action: @Sendable () async throws -> Execution) async throws -> Execution {
        guard !root.isEmpty else { return try await action() }
        let folder = Terminal.enter(root)
        let before = folder.flatMap(ProjectInventory.capture)
        let result = try await action()
        let after = folder.flatMap(ProjectInventory.capture)
        var report = result.report
        if let before, let after {
            let ignore = before.skipped.union(after.skipped)
            // Never invent creations or deletions when one inventory is incomplete.
            let left = before.text.filter { !ignore.contains($0.key) && (!after.partial || after.text[$0.key] != nil) }
            let right = after.text.filter { !ignore.contains($0.key) && (!before.partial || before.text[$0.key] != nil) }
            report.changes = diff(left, right, before.partial || after.partial || !ignore.isEmpty)
        } else {
            report.changes = Changes(files: [], partial: true)
        }
        var tracked = result
        tracked.report = report
        return tracked
    }
}
