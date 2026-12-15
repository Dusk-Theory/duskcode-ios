import Foundation

extension String {
    /// Empty or only whitespace and newlines.
    public var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
