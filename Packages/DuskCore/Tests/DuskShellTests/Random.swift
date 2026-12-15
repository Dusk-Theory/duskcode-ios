// Deterministic input for the property and fuzz tests: SplitMix64 with fixed seeds, so a
// failure names the seed and case that reproduce it.

/// SplitMix64 (Steele, Lea, Flood 2014): small, fast, and the same sequence on every run.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Seeds every property test uses, and the number of cases per seed.
enum Property {
    static let seeds: [UInt64] = [0x5EED_0001, 0xD05C_C0DE, 0x0BAD_F00D]
    /// 3 seeds × 400 = 1200 cases per property.
    static let casesPerSeed = 400

    /// How long `work` takes, robust to a loaded machine: once a run is over `bound` it is
    /// timed twice more and the fastest run counts. A pathological input is slow on every
    /// run; one that was only descheduled (parallel tests, a busy CI host) is not slow three
    /// times in a row. The bound stays tight, so the time tests still catch real slowness.
    static func time(within bound: Duration, _ work: () throws -> Void) rethrows -> Duration {
        let clock = ContinuousClock()
        var best = try clock.measure(work)
        for _ in 0..<2 where best >= bound {
            best = min(best, try clock.measure(work))
        }
        return best
    }

    /// Run `body` for every case of every seed with a generator positioned for that case.
    static func check(_ body: (inout SplitMix64, _ seed: UInt64, _ index: Int) throws -> Void) rethrows {
        for seed in seeds {
            var rng = SplitMix64(seed: seed)
            for index in 0..<casesPerSeed {
                try body(&rng, seed, index)
            }
        }
    }
}

extension SplitMix64 {
    /// Characters that matter to sh and to the parser.
    static let shellSyntax: [Unicode.Scalar] = ["'", "\"", "\\", "$", "`", ";", "&", "|", "#", "~", "<", ">",
                                                 "(", ")", "{", "}", "*", "?", "[", "]", "!", "=", "/", ".", "-",
                                                 " ", "\t", "\n", "\r"]
    /// Scalars that join with a neighbour into one Character: combining marks, joiners,
    /// variation selectors, a regional indicator and a Prepend character.
    static let joining: [Unicode.Scalar] = ["\u{0301}", "\u{0338}", "\u{200D}", "\u{FE0F}", "\u{20E3}",
                                             "\u{1F1FA}", "\u{0600}", "\u{093F}"]
    /// Control and format characters: NUL, escape, DEL, C1, bidi overrides, zero width.
    static let unusual: [Unicode.Scalar] = ["\u{0}", "\u{1}", "\u{1B}", "\u{7F}", "\u{85}", "\u{9B}",
                                             "\u{202E}", "\u{2066}", "\u{200B}", "\u{FEFF}", "\u{A0}", "\u{3000}"]

    mutating func int(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }

    mutating func pick<T>(_ items: [T]) -> T { items[int(0...items.count - 1)] }

    /// One scalar, weighted toward the classes above.
    mutating func scalar() -> Unicode.Scalar {
        switch int(0...9) {
        case 0...2: return Unicode.Scalar(UInt8(int(0x20...0x7E)))
        case 3...4: return pick(Self.shellSyntax)
        case 5: return pick(Self.joining)
        case 6: return pick(Self.unusual)
        case 7: return Unicode.Scalar(UInt8(int(0...0x1F)))
        default:
            // Any valid scalar: BMP letters, CJK, astral emoji, private use.
            while true {
                if let scalar = Unicode.Scalar(UInt32(int(0x80...0x10FFFF))) { return scalar }
            }
        }
    }

    /// A string of 0...`length` scalars from `scalar()`.
    mutating func string(maxLength length: Int = 24) -> String {
        var text = String.UnicodeScalarView()
        for _ in 0..<int(0...length) { text.append(scalar()) }
        return String(text)
    }
}
