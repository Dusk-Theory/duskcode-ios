import Foundation

/// Keep assistant/tool envelopes atomic when sliding the working window. Count each round
/// once instead of re-tokenizing every prior result.
struct ToolWindow {
    let start: Int
    let base: Int
    private(set) var cost = 0
    private var rounds: [(length: Int, tokens: Int)] = []
    private let tokens: any TokenCounter

    init(request: [String: Any], tokens: any TokenCounter) {
        start = (request["messages"] as? [Any])?.count ?? 0
        // Pictures count by their size, not by the characters of their base64 data.
        let text = OpenAIChatWire.withoutPictures(request)
        base = tokens.count(JSON.string(text.body)) + text.pictureTokens
        self.tokens = tokens
    }

    /// Appends one round, drops the oldest rounds past the soft limit and reports whether
    /// any were dropped. Throws `dusk.result_too_large` past the hard limit.
    mutating func push(_ request: inout [String: Any], _ group: [[String: Any]], _ s: Settings, trimAt: Int) throws -> Bool {
        let cost = tokens.count(JSON.string(group))
        var messages = request["messages"] as? [[String: Any]] ?? []
        rounds.append((group.count, cost))
        self.cost += cost
        messages.append(contentsOf: group)
        let hard = s.autoLimit == 0 ? Int.max : max(s.autoLimit - s.outputLimit, 0)
        let soft: Int
        if trimAt == 0 {
            soft = .max
        } else if s.autoLimit == 0 {
            soft = base + 64_000
        } else {
            soft = min(hard, s.autoLimit * trimAt / 100)
        }
        var removed = 0
        while rounds.count > 1, base + self.cost > soft {
            let round = rounds.removeFirst()
            self.cost -= round.tokens
            removed += round.length
        }
        if removed > 0 {
            messages.removeSubrange(start..<(start + removed))
        }
        request["messages"] = messages
        guard base + self.cost <= hard else { throw DuskError.resultTooLarge }
        return removed > 0
    }
}
