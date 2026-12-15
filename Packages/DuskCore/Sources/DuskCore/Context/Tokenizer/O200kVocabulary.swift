import Foundation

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
