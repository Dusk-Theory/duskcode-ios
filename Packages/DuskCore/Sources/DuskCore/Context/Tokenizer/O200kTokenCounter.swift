// o200k_base BPE tokenizer: tiktoken's `encode_ordinary` (special tokens are plain text),
// counting only. The vocabulary is the unmodified o200k_base.tiktoken file in this folder.
import Foundation

public struct O200kTokenCounter: TokenCounter {
    public init() {}

    public func count(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        guard let vocabulary = O200kVocabulary.shared else {
            return (text.utf8.count + 3) / 4
        }
        let scalars = Array(text.unicodeScalars)
        var total = 0
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        O200kSplitter.split(scalars) { start, end in
            bytes.removeAll(keepingCapacity: true)
            for index in start..<end {
                appendUTF8(scalars[index], to: &bytes)
            }
            total += vocabulary.count(piece: bytes)
        }
        return total
    }
}

@inline(__always)
private func appendUTF8(_ scalar: Unicode.Scalar, to bytes: inout [UInt8]) {
    let v = scalar.value
    switch v {
    case ..<0x80:
        bytes.append(UInt8(v))
    case ..<0x800:
        bytes.append(UInt8(0xC0 | (v >> 6)))
        bytes.append(UInt8(0x80 | (v & 0x3F)))
    case ..<0x10000:
        bytes.append(UInt8(0xE0 | (v >> 12)))
        bytes.append(UInt8(0x80 | ((v >> 6) & 0x3F)))
        bytes.append(UInt8(0x80 | (v & 0x3F)))
    default:
        bytes.append(UInt8(0xF0 | (v >> 18)))
        bytes.append(UInt8(0x80 | ((v >> 12) & 0x3F)))
        bytes.append(UInt8(0x80 | ((v >> 6) & 0x3F)))
        bytes.append(UInt8(0x80 | (v & 0x3F)))
    }
}
