import Foundation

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
