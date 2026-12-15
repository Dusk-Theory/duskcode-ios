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

// MARK: - Pre-tokenization

/// A hand-written matcher for the o200k_base pattern, with the same leftmost-first,
/// backtracking result as the regex tiktoken uses:
///
///     [^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+(?i:'s|'t|'re|'ve|'m|'ll|'d)?
///     |[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?
///     |\p{N}{1,3}
///     | ?[^\s\p{L}\p{N}]+[\r\n/]*
///     |\s*[\r\n]+
///     |\s+(?!\S)
///     |\s+
enum O200kSplitter {
    /// Character classes of one scalar, as bit flags.
    private struct Kind: OptionSet {
        let rawValue: UInt8
        static let letter = Kind(rawValue: 1)      // \p{L}
        static let number = Kind(rawValue: 2)      // \p{N}
        static let upper = Kind(rawValue: 4)       // [\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]
        static let lower = Kind(rawValue: 8)       // [\p{Ll}\p{Lm}\p{Lo}\p{M}]
        static let space = Kind(rawValue: 16)      // \s
        static let newline = Kind(rawValue: 32)    // [\r\n]
    }

    private static func kind(_ scalar: Unicode.Scalar) -> Kind {
        let v = scalar.value
        if v < 0x80 {
            switch v {
            case 0x41...0x5A: return [.letter, .upper]
            case 0x61...0x7A: return [.letter, .lower]
            case 0x30...0x39: return .number
            case 0x0A, 0x0D: return [.space, .newline]
            case 0x09, 0x0B, 0x0C, 0x20: return .space
            default: return []
            }
        }
        var kind: Kind = scalar.properties.isWhitespace ? .space : []
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .titlecaseLetter: kind.formUnion([.letter, .upper])
        case .lowercaseLetter: kind.formUnion([.letter, .lower])
        case .modifierLetter, .otherLetter: kind.formUnion([.letter, .upper, .lower])
        case .nonspacingMark, .spacingMark, .enclosingMark: kind.formUnion([.upper, .lower])
        case .decimalNumber, .letterNumber, .otherNumber: kind.insert(.number)
        default: break
        }
        return kind
    }

    /// Calls `piece` with the scalar range of every match, in order.
    static func split(_ scalars: [Unicode.Scalar], piece: (Int, Int) -> Void) {
        let n = scalars.count
        var kinds = [Kind](repeating: [], count: n)
        for i in 0..<n { kinds[i] = kind(scalars[i]) }
        kinds.withUnsafeBufferPointer { k in
            scalars.withUnsafeBufferPointer { s in
                var i = 0
                while i < n {
                    if let end = match(k, s, at: i) {
                        piece(i, end)
                        i = end
                    } else {
                        i += 1 // Unreachable with this pattern; the regex would skip it too.
                    }
                }
            }
        }
    }

    private static func match(_ k: UnsafeBufferPointer<Kind>, _ s: UnsafeBufferPointer<Unicode.Scalar>, at i: Int) -> Int? {
        let n = k.count
        // [^\r\n\p{L}\p{N}]? — any scalar but a newline, letter or number may lead a word.
        let canLead = k[i].isDisjoint(with: [.newline, .letter, .number])

        // Alternative 1: lead? upper* lower+ contraction?
        let leads = canLead ? 2 : 1
        for t in 0..<leads {
            let start = i + (canLead ? 1 - t : 0)
            var upperEnd = start
            while upperEnd < n, k[upperEnd].contains(.upper) { upperEnd += 1 }
            var at = upperEnd
            while at >= start {
                if at < n, k[at].contains(.lower) {
                    var end = at
                    while end < n, k[end].contains(.lower) { end += 1 }
                    return contraction(s, end)
                }
                at -= 1
            }
        }
        // Alternative 2: lead? upper+ lower* contraction?
        for t in 0..<leads {
            let start = i + (canLead ? 1 - t : 0)
            var end = start
            while end < n, k[end].contains(.upper) { end += 1 }
            if end > start {
                while end < n, k[end].contains(.lower) { end += 1 }
                return contraction(s, end)
            }
        }
        // Alternative 3: \p{N}{1,3}
        if k[i].contains(.number) {
            var end = i + 1
            while end < n, end < i + 3, k[end].contains(.number) { end += 1 }
            return end
        }
        // Alternative 4: ' '? [^\s\p{L}\p{N}]+ [\r\n/]*
        do {
            let start = s[i] == " " ? i + 1 : i
            var end = start
            while end < n, k[end].isDisjoint(with: [.space, .letter, .number]) { end += 1 }
            if end > start {
                while end < n, k[end].contains(.newline) || s[end] == "/" { end += 1 }
                return end
            }
        }
        guard k[i].contains(.space) else { return nil }
        var spaceEnd = i
        while spaceEnd < n, k[spaceEnd].contains(.space) { spaceEnd += 1 }
        // Alternative 5: \s*[\r\n]+ — up to the last newline of the run.
        var last = spaceEnd - 1
        while last >= i, !k[last].contains(.newline) { last -= 1 }
        if last >= i { return last + 1 }
        // Alternative 6: \s+(?!\S) — the run, but leave one space before a non-space.
        if spaceEnd == n { return n }
        if spaceEnd - 1 > i { return spaceEnd - 1 }
        // Alternative 7: \s+
        return spaceEnd
    }

    /// (?i:'s|'t|'re|'ve|'m|'ll|'d)? after `end`.
    private static func contraction(_ s: UnsafeBufferPointer<Unicode.Scalar>, _ end: Int) -> Int {
        let n = s.count
        guard end + 1 < n, s[end] == "'" else { return end }
        func lower(_ at: Int) -> UInt32 {
            let v = s[at].value
            return (0x41...0x5A).contains(v) ? v + 0x20 : v
        }
        switch lower(end + 1) {
        case 0x73, 0x74, 0x6D, 0x64: // s t m d
            return end + 2
        case 0x72, 0x76: // r v -> 're 've
            return end + 2 < n && lower(end + 2) == 0x65 ? end + 3 : end
        case 0x6C: // l -> 'll
            return end + 2 < n && lower(end + 2) == 0x6C ? end + 3 : end
        default:
            return end
        }
    }
}

// MARK: - Vocabulary and byte-pair merge

/// The o200k_base ranks in an open-addressing table over one byte buffer, so lookups of
/// a slice allocate nothing.
final class O200kVocabulary: Sendable {
    static let shared: O200kVocabulary? = {
        guard let url = Bundle.module.url(forResource: "o200k_base", withExtension: "tiktoken"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return O200kVocabulary(data)
    }()

    private let bytes: [UInt8]
    private let offsets: [UInt32]
    private let lengths: [UInt16]
    private let ranks: [UInt32]
    private let slots: [Int32]
    private let mask: Int

    init?(_ file: Data) {
        var bytes: [UInt8] = []
        var offsets: [UInt32] = []
        var lengths: [UInt16] = []
        var ranks: [UInt32] = []
        bytes.reserveCapacity(file.count * 3 / 4)
        offsets.reserveCapacity(200_000)
        lengths.reserveCapacity(200_000)
        ranks.reserveCapacity(200_000)
        let ok = file.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            let src = raw.bindMemory(to: UInt8.self)
            var at = 0
            let n = src.count
            while at < n {
                var lineEnd = at
                while lineEnd < n, src[lineEnd] != 0x0A { lineEnd += 1 }
                if lineEnd > at {
                    var space = at
                    while space < lineEnd, src[space] != 0x20 { space += 1 }
                    guard space < lineEnd else { return false }
                    let offset = bytes.count
                    guard Self.decodeBase64(src, at, space, into: &bytes) else { return false }
                    var rank: UInt32 = 0
                    for j in (space + 1)..<lineEnd {
                        let d = src[j]
                        if d == 0x0D { continue }
                        guard (0x30...0x39).contains(d) else { return false }
                        rank = rank * 10 + UInt32(d - 0x30)
                    }
                    offsets.append(UInt32(offset))
                    lengths.append(UInt16(bytes.count - offset))
                    ranks.append(rank)
                }
                at = lineEnd + 1
            }
            return true
        }
        guard ok, !ranks.isEmpty else { return nil }
        var size = 1
        while size < ranks.count * 2 { size <<= 1 }
        var slots = [Int32](repeating: -1, count: size)
        let mask = size - 1
        bytes.withUnsafeBufferPointer { b in
            for entry in 0..<ranks.count {
                let start = Int(offsets[entry])
                var slot = Self.hash(b, start, start + Int(lengths[entry])) & mask
                while slots[slot] >= 0 { slot = (slot + 1) & mask }
                slots[slot] = Int32(entry)
            }
        }
        self.bytes = bytes
        self.offsets = offsets
        self.lengths = lengths
        self.ranks = ranks
        self.slots = slots
        self.mask = mask
    }

    private static func decodeBase64(_ src: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int, into out: inout [UInt8]) -> Bool {
        var acc: UInt32 = 0
        var bits = 0
        for j in from..<to {
            let c = src[j]
            let v: UInt32
            switch c {
            case 0x41...0x5A: v = UInt32(c - 0x41)
            case 0x61...0x7A: v = UInt32(c - 0x61 + 26)
            case 0x30...0x39: v = UInt32(c - 0x30 + 52)
            case 0x2B: v = 62
            case 0x2F: v = 63
            case 0x3D: continue
            default: return false
            }
            acc = (acc << 6) | v
            bits += 6
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((acc >> UInt32(bits)) & 0xFF))
            }
        }
        return true
    }

    @inline(__always)
    private static func hash(_ b: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int) -> Int {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for j in start..<end {
            h = (h ^ UInt64(b[j])) &* 0x0000_0100_0000_01B3
        }
        return Int(truncatingIfNeeded: h ^ (h >> 29))
    }

    /// The rank of `piece[start..<end]`, or `UInt32.max` when it is not a token.
    @inline(__always)
    private func rank(_ piece: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int,
                      _ vb: UnsafeBufferPointer<UInt8>) -> UInt32 {
        let length = end - start
        var slot = Self.hash(piece, start, end) & mask
        while true {
            let entry = Int(slots[slot])
            if entry < 0 { return .max }
            if Int(lengths[entry]) == length {
                let offset = Int(offsets[entry])
                var same = true
                for j in 0..<length where vb[offset + j] != piece[start + j] {
                    same = false
                    break
                }
                if same { return ranks[entry] }
            }
            slot = (slot + 1) & mask
        }
    }

    /// The number of tokens of one pre-tokenized piece (tiktoken `byte_pair_encode`).
    func count(piece: [UInt8]) -> Int {
        guard !piece.isEmpty else { return 0 }
        return piece.withUnsafeBufferPointer { p in
            bytes.withUnsafeBufferPointer { vb in
                if piece.count == 1 || rank(p, 0, p.count, vb) != .max { return 1 }
                return p.count < 256 ? mergeSmall(p, vb) : mergeLarge(p, vb)
            }
        }
    }

    /// Both merge strategies on one piece of at least two bytes (tests).
    func mergeCounts(_ piece: [UInt8]) -> (small: Int, large: Int) {
        piece.withUnsafeBufferPointer { p in
            bytes.withUnsafeBufferPointer { vb in (mergeSmall(p, vb), mergeLarge(p, vb)) }
        }
    }

    /// tiktoken's `_byte_pair_merge`: repeatedly merge the lowest-ranked adjacent pair,
    /// the leftmost one on ties.
    func mergeSmall(_ p: UnsafeBufferPointer<UInt8>, _ vb: UnsafeBufferPointer<UInt8>) -> Int {
        let n = p.count
        var starts = [Int](0...n)
        var pair = [UInt32](repeating: .max, count: n + 1)
        for i in 0..<(n - 1) { pair[i] = rank(p, i, i + 2, vb) }
        var parts = n + 1 // number of boundaries
        while true {
            var best = UInt32.max
            var at = -1
            for i in 0..<(parts - 1) where pair[i] < best {
                best = pair[i]
                at = i
            }
            if at < 0 { break }
            func rankAt(_ i: Int) -> UInt32 {
                i + 3 < parts ? rank(p, starts[i], starts[i + 3], vb) : .max
            }
            if at > 0 { pair[at - 1] = rankAt(at - 1) }
            pair[at] = rankAt(at)
            starts.remove(at: at + 1)
            pair.remove(at: at + 1)
            parts -= 1
        }
        return parts - 1
    }

    /// The same merge order with a heap and a linked list, for long pieces.
    func mergeLarge(_ p: UnsafeBufferPointer<UInt8>, _ vb: UnsafeBufferPointer<UInt8>) -> Int {
        let n = p.count
        // Parts are byte ranges [start[i], start[next[i]]); next == n marks the end.
        var next = [Int](1...n)
        var prev = [Int](-1..<(n - 1))
        var alive = [Bool](repeating: true, count: n)
        var pairRank = [UInt32](repeating: .max, count: n)
        var heap = PairHeap()
        for i in 0..<(n - 1) {
            let r = rank(p, i, i + 2, vb)
            pairRank[i] = r
            if r != .max { heap.push(r, i) }
        }
        var parts = n
        while let (r, i) = heap.pop() {
            guard alive[i], pairRank[i] == r, next[i] < n else { continue }
            let j = next[i]
            // Merge part j into part i.
            alive[j] = false
            next[i] = next[j]
            if next[j] < n { prev[next[j]] = i }
            parts -= 1
            if next[i] < n {
                let r2 = rank(p, i, next[next[i]], vb)
                pairRank[i] = r2
                if r2 != .max { heap.push(r2, i) }
            } else {
                pairRank[i] = .max
            }
            let before = prev[i]
            if before >= 0 {
                let r3 = rank(p, before, next[i], vb)
                pairRank[before] = r3
                if r3 != .max { heap.push(r3, before) }
            }
        }
        return parts
    }
}

/// Min-heap of (rank, start), the leftmost start first among equal ranks.
private struct PairHeap {
    private var items: [(UInt32, Int)] = []

    private static func less(_ a: (UInt32, Int), _ b: (UInt32, Int)) -> Bool {
        a.0 != b.0 ? a.0 < b.0 : a.1 < b.1
    }

    mutating func push(_ rank: UInt32, _ at: Int) {
        items.append((rank, at))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard Self.less(items[child], items[parent]) else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> (UInt32, Int)? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let l = 2 * parent + 1, r = l + 1
                var best = parent
                if l < items.count, Self.less(items[l], items[best]) { best = l }
                if r < items.count, Self.less(items[r], items[best]) { best = r }
                if best == parent { break }
                items.swapAt(parent, best)
                parent = best
            }
        }
        return top
    }
}
