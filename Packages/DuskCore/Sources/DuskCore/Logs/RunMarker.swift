// How the next launch learns that the app did not end well. The marker file exists while
// the app is in front; it is removed when the app goes to the background, where iOS may end
// it at any time without that being a fault. A marker found at launch means the process
// ended while in front: a crash, a watchdog or a memory kill.
import Foundation

public struct RunMarker: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// When the session that left the marker began, if one did; reads, does not remove.
    /// Call once at launch, before the first `mark`.
    public func unclean() -> Date? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let millis = Int64(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        return Date(timeIntervalSince1970: Double(millis ?? 0) / 1000)
    }

    /// The app came to the front.
    public func mark(_ now: Date = Date()) {
        let millis = Int64((now.timeIntervalSince1970 * 1000).rounded())
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Best effort: without the marker an unclean exit goes unnoticed, nothing else fails.
        try? Data(String(millis).utf8).write(to: url, options: [.atomic])
    }

    /// The app left the front, or ended cleanly.
    public func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
