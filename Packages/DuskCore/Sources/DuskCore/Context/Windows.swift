// Adapted from duskcode projects/core/src/providers/windows.rs (MIT).
//
// Context windows the catalogue does not report: the input limit of known model families,
// and the limit a provider names when it refuses a request as too large.
//
// OpenAI's `/v1/models` and many compatible servers list model IDs alone, so without this
// table a 1M model was taken at the 128k of an unknown one and compacted far too early.
// Only families that one vendor serves are listed, as their window is a property of the
// model: an open-weights model runs with whatever window its server gives it.
import Foundation

enum ContextWindows {
    /// Input limits by ID prefix; the longest prefix that matches wins.
    static let known: [(prefix: String, window: Int)] = [
        // OpenAI. The GPT-5 family takes 272k in of its 400k window.
        ("gpt-5", 272_000),
        ("gpt-5-chat", 128_000),
        ("gpt-4.1", 1_047_576),
        ("gpt-4o", 128_000),
        ("o1", 200_000),
        ("o1-mini", 128_000),
        ("o3", 200_000),
        ("o4-mini", 200_000),
        ("codex-mini", 200_000),
        // Anthropic: 1M from the 4.6 models on, 200k before.
        ("claude-", 200_000),
        ("claude-opus-4-6", 1_000_000),
        ("claude-opus-4-7", 1_000_000),
        ("claude-opus-4-8", 1_000_000),
        ("claude-opus-5", 1_000_000),
        ("claude-sonnet-4-6", 1_000_000),
        ("claude-sonnet-5", 1_000_000),
        ("claude-haiku-5", 1_000_000),
        ("claude-fable", 1_000_000),
        ("claude-mythos", 1_000_000),
        // Google.
        ("gemini-1.5-pro", 2_097_152),
        ("gemini-1.5-flash", 1_048_576),
        ("gemini-2", 1_048_576),
        ("gemini-3", 1_048_576),
        // xAI.
        ("grok-3", 131_072),
        ("grok-4", 256_000),
        ("grok-4-fast", 2_000_000),
        ("grok-4-1-fast", 2_000_000),
        ("grok-code-fast", 256_000),
    ]

    /// The input limit of a known model family, by its ID as a provider or a proxy names
    /// it: `gpt-4.1-mini-2025-04-14`, `openai/gpt-4.1`, `us.anthropic.claude-opus-4-6-v1`.
    static func knownWindow(_ modelID: String) -> Int? {
        let lowered = asciiLowercased(modelID)
        var id = Substring(lowered.split(separator: "/", omittingEmptySubsequences: false).last ?? "")
        // Cloud IDs put a region and a vendor before the name.
        if let at = id.range(of: "claude-") {
            id = id[at.lowerBound...]
        }
        var best: (length: Int, window: Int)?
        for (prefix, window) in known where id.hasPrefix(prefix) {
            let rest = id.dropFirst(prefix.count)
            // `o3` is not `o30`; `claude-` and `gemini-2` end where a name may go on.
            guard prefix.hasSuffix("-") || rest.isEmpty || "-.@:".contains(rest.first!) else { continue }
            if best == nil || prefix.count > best!.length {
                best = (prefix.count, window)
            }
        }
        return best?.window
    }

    /// The window a provider names in its refusal of a request as too large, in the words
    /// of OpenAI, Anthropic, Gemini, vLLM, llama.cpp, Mistral and the proxies that pass
    /// them on.
    static func refusedWindow(_ message: String) -> Int? {
        let words = asciiLowercased(message)
        // The number right after each phrase, or before it for Anthropic's and Mistral's.
        let after = [
            "maximum context length is",
            "maximum number of tokens allowed (",
            "available context size (",
            "context window of",
            "context length of",
        ]
        let before = ["maximum context length", "maximum"]
        for phrase in after {
            if let window = numberAfter(words, phrase) { return window }
        }
        // "prompt is too long: 215000 tokens > 200000 maximum"; "too large for model with
        // 32768 maximum context length".
        guard let at = words.range(of: "too long") ?? words.range(of: "too large") else { return nil }
        let rest = words[at.lowerBound...]
        for phrase in before {
            if let window = numberBefore(rest, " " + phrase) { return window }
        }
        return nil
    }

    private static func asciiLowercased(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            (0x41...0x5A).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x20)! : scalar
        }))
    }

    private static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    private static func parse(_ digits: String) -> Int? {
        // Rust parses into u64: overflow is no number. The caller also checks the i32 range.
        guard let n = UInt64(digits), n > 0, n <= UInt64(Int.max) else { return nil }
        return Int(n)
    }

    private static func numberAfter(_ words: String, _ phrase: String) -> Int? {
        guard let at = words.range(of: phrase) else { return nil }
        let rest = words[at.upperBound...].drop(while: { $0.isWhitespace })
        let digits = String(rest.prefix(while: { isDigit($0) || $0 == "," }).filter(isDigit))
        return parse(digits)
    }

    private static func numberBefore(_ words: Substring, _ phrase: String) -> Int? {
        guard let at = words.range(of: phrase) else { return nil }
        var head = words[..<at.lowerBound]
        while let last = head.last, last.isWhitespace { head = head.dropLast() }
        let tail = head.reversed().prefix(while: { isDigit($0) || $0 == "," })
        let digits = String(tail.reversed().filter(isDigit))
        return parse(digits)
    }
}
