import Foundation

/// Token counting with the o200k_base BPE vocabulary (`context::count`, tiktoken's
/// `encode_ordinary`: special tokens are plain text).
public protocol TokenCounter: Sendable {
    func count(_ text: String) -> Int
}
