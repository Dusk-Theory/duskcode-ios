import Foundation

/// Local comparison of two project inventories (path -> text).
/// Paths in sorted order; at most 40 files and 24000 patch characters in total, 10000 per
/// file, beyond which `partial`/`truncated` are set; `kind` is "added", "deleted" or
/// "modified"; `patch` is a unified diff with 3 lines of context and `added`/`removed`
/// count changed lines. The result never leaves the device.
public protocol Differ: Sendable {
    func compare(before: [String: String], after: [String: String], partial: Bool) -> Changes
}
