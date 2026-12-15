import Foundation
import Testing
@testable import DuskCore

// MARK: - Tokenizer

/// Counts of tiktoken's o200k_base `encode_ordinary`. Typed explicitly: as an untyped
/// literal inside `@Test(arguments:)` it exceeds the type checker's time limit.
private let tiktokenCounts: [(String, Int)] = [
    ("hello world", 2),
    ("Hello, world!", 4),
    ("don't stop", 2),
    ("WE'LL GO", 4),
    ("I'm 12345678 years", 6),
    ("Привет, мир! Как дела?", 8),
    ("こんにちは世界", 2),
    ("fn main() {\n    println!(\"hi\");\n}\n", 10),
    (String(repeating: "a", count: 300), 38),
    (String(repeating: "=", count: 1000), 16),
    (String(repeating: "ab", count: 400), 200),
    (String(repeating: "😀", count: 50), 50),
    (String(repeating: " ", count: 100) + "x", 3),
    ("x" + String(repeating: " ", count: 100), 3),
    ("<|endoftext|> is plain text", 10),
    ("https://example.org/v1/chat/completions?x=1", 14),
    ("\t\tindented\r\n\r\nlines  \n", 7),
    ("Ǆemo ǅungla ʰello e\u{301}te\u{301}", 16),
    ("١٢٣٤٥ Ⅻ ²³ ½", 13),
    ("日本語のテキストと English mixed 文章。", 12),
    ("    def f(x):\n        return x ** 2\n", 12),
    ("", 0),
]

@Test(arguments: tiktokenCounts)
func o200kCountsMatchTiktoken(text: String, tokens: Int) {
    #expect(O200kTokenCounter().count(text) == tokens)
}

@Test func vocabularyLoadsFromTheBundle() throws {
    let vocabulary = try #require(O200kVocabulary.shared)
    #expect(vocabulary.count(piece: Array("hello".utf8)) == 1)
    #expect(vocabulary.count(piece: [0xFF]) == 1)
}

/// Seeded generator so a failure can be replayed.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Test func heapMergeAgreesWithTiktokensMerge() throws {
    let vocabulary = try #require(O200kVocabulary.shared)
    var random = SplitMix(state: 42)
    let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJ0123456789+/=-_ ".utf8) + [0xD0, 0xB0, 0xE4, 0xB8]
    for _ in 0..<500 {
        let length = Int.random(in: 2...300, using: &random)
        let piece = (0..<length).map { _ in alphabet.randomElement(using: &random)! }
        let counts = vocabulary.mergeCounts(piece)
        #expect(counts.small == counts.large, "\(piece)")
    }
}

/// The hand-written matcher gives the same pieces as the o200k_base regex (ICU here; ICU's
/// `\s` differs from Unicode White_Space only in U+000B and U+0085, left out of the pool).
@Test func splitterMatchesTheRegex() throws {
    let pattern = [
        #"[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+(?i:'s|'t|'re|'ve|'m|'ll|'d)?"#,
        #"[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?"#,
        #"\p{N}{1,3}"#,
        #" ?[^\s\p{L}\p{N}]+[\r\n/]*"#,
        #"\s*[\r\n]+"#,
        #"\s+(?!\S)"#,
        #"\s+"#,
    ].joined(separator: "|")
    let regex = try NSRegularExpression(pattern: pattern)
    let pool: [String] = Array("abcxyzABCXYZ0189 \n\r\t.,;:!?'\"-_=+/\\()[]{}<>@#$%&*`~|").map(String.init)
        + ["а", "Ж", "中", "ひ", "한", "\u{301}", "\u{308}", "\u{2B0}", "\u{1C5}", "\u{A0}", "\u{2028}", "\u{C}",
           "\u{3000}", "Ⅻ", "²", "½", "٣", "😀", "👍🏽", "\u{200B}", "ß", "ﬁ", "\u{FEFF}", "\u{E01}\u{E34}",
           "'s", "'S", "'ll", "'Re", "'ve", "'d", "'m", "'t", "'x", "\r\n", "  \n", " /", " //\n"]
    var random = SplitMix(state: 7)
    for _ in 0..<2000 {
        let text = (0..<Int.random(in: 1...30, using: &random)).map { _ in pool.randomElement(using: &random)! }.joined()
        let ns = text as NSString
        let expected = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        let scalars = Array(text.unicodeScalars)
        var pieces: [String] = []
        O200kSplitter.split(scalars) { start, end in
            pieces.append(String(String.UnicodeScalarView(scalars[start..<end])))
        }
        #expect(pieces == expected, "\(text.debugDescription)")
    }
}

// MARK: - Windows

@Test func knownWindowsByFamily() {
    let planner = DefaultContextPlanner()
    #expect(planner.knownWindow(model: "gpt-4.1-mini-2025-04-14") == 1_047_576)
    #expect(planner.knownWindow(model: "openai/gpt-4.1") == 1_047_576)
    #expect(planner.knownWindow(model: "us.anthropic.claude-opus-4-6-v1") == 1_000_000)
    #expect(planner.knownWindow(model: "claude-3-5-sonnet") == 200_000)
    #expect(planner.knownWindow(model: "GPT-5-chat-latest") == 128_000)
    #expect(planner.knownWindow(model: "gpt-5") == 272_000)
    #expect(planner.knownWindow(model: "o3") == 200_000)
    #expect(planner.knownWindow(model: "o30") == nil)
    #expect(planner.knownWindow(model: "o1-mini") == 128_000)
    #expect(planner.knownWindow(model: "grok-4-fast-reasoning") == 2_000_000)
    #expect(planner.knownWindow(model: "gemini-2.5-pro") == 1_048_576)
    #expect(planner.knownWindow(model: "llama-3-70b") == nil)
    #expect(planner.knownWindow(model: "") == nil)
}

@Test func refusedWindowsInEachProvidersWords() {
    let planner = DefaultContextPlanner()
    #expect(planner.refusedWindow(message: "This model's maximum context length is 8192 tokens. However, you requested 9000") == 8192)
    #expect(planner.refusedWindow(message: "prompt is too long: 215000 tokens > 200000 maximum") == 200_000)
    #expect(planner.refusedWindow(message: "Prompt too large for model with 32,768 maximum context length") == 32_768)
    #expect(planner.refusedWindow(message: "The input token count exceeds the maximum number of tokens allowed (1048576).") == 1_048_576)
    #expect(planner.refusedWindow(message: "request exceeds the available context size (4096 tokens)") == 4096)
    #expect(planner.refusedWindow(message: "exceeds the context window of 131072 tokens") == 131_072)
    #expect(planner.refusedWindow(message: "Input is longer than the context length of 16384") == 16384)
    #expect(planner.refusedWindow(message: "rate limited, try again") == nil)
    #expect(planner.refusedWindow(message: "maximum context length is 0") == nil)
}

// MARK: - Plan

private func history(_ count: Int, pinned: Int? = nil, content: String = String(repeating: "text ", count: 10)) -> [Message] {
    (0..<count).map { i in
        Message(role: i % 2 == 0 ? "user" : "assistant", content: content, id: Int64(i), pinned: i == pinned)
    }
}

@Test func windowsKeepCompletePinnedTurnsAndBudgetNotes() {
    let planner = DefaultContextPlanner()
    var s = Settings(prompt: "")
    var policy = Policy(turns: 1, threshold: 80, note: "remember")
    let messages = history(6, pinned: 1)
    let plan1 = planner.plan(settings: s, remote: true, history: messages, project: nil, policy: policy, draft: 5)
    #expect(plan1.keep == [true, true, false, false, true, true])
    #expect(plan1.usage.note > 0 && plan1.usage.omitted == 2)
    #expect(plan1.usage.pinned > 0 && plan1.usage.history == 2 * plan1.usage.pinned)
    policy.turns = 0
    s.autoLimit = 64
    let plan2 = planner.plan(settings: s, remote: true, history: messages, project: nil, policy: policy, draft: 40)
    #expect(plan2.keep == [true, true, false, false, false, false])
    policy.threshold = 0
    #expect(planner.plan(settings: s, remote: true, history: messages, project: nil, policy: policy, draft: 40).usage.omitted == 0)
}

@Test func planCountsEachSource() {
    let tokens = O200kTokenCounter()
    let planner = DefaultContextPlanner(tokens: tokens)
    let s = Settings(prompt: "Be brief.", outputLimit: 300, termux: false, terminalTool: true, labels: false)
    let project = Project(id: 1, name: "p", path: "p", termux: true, note: "Use tabs.")
    let policy = Policy(turns: -1, threshold: 85, note: "")
    let plan = planner.plan(settings: s, remote: true, history: history(4), project: project, policy: policy, draft: 7)
    #expect(plan.prompt == "Be brief.\n\nProject instructions:\nUse tabs.")
    #expect(plan.usage.system == tokens.count("Be brief."))
    #expect(plan.usage.project == tokens.count("\n\nProject instructions:\nUse tabs."))
    // The project's shell decides the tool description.
    var shell = s
    shell.termux = true
    #expect(plan.usage.tools == tokens.count(ToolCatalog.standard.json(shell)))
    #expect(plan.usage.note == 0 && plan.usage.reserve == 300 && plan.usage.draft == 7)
    // turns = -1 sends no history at all.
    #expect(plan.keep == [false, false, false, false] && plan.usage.omitted == 4 && plan.usage.history == 0)
    let local = planner.plan(settings: s, remote: false, history: [], project: nil, policy: .default, draft: 0)
    #expect(local.usage.tools == 0 && local.keep.isEmpty)
    let blankNote = Project(id: 1, name: "p", path: "p", termux: false, note: "  \n")
    #expect(planner.plan(settings: s, remote: true, history: [], project: blankNote, policy: .default, draft: 0).prompt == "Be brief.")
}

@Test func planLeavesRoomForTheReserve() {
    let planner = DefaultContextPlanner()
    // The threshold share is above window minus reserve, so the reserve decides.
    let s = Settings(prompt: "", autoLimit: 200, outputLimit: 150)
    let plan = planner.plan(settings: s, remote: false, history: history(6), project: nil,
                            policy: Policy(turns: 0, threshold: 95, note: ""), draft: 0)
    #expect(plan.usage.history <= 50)
    #expect(plan.keep.suffix(2) == [true, true] && plan.keep.prefix(2) == [false, false])
}

@Test func summaryIsToolFreeAndPreservesRecentHistory() throws {
    let planner = DefaultContextPlanner()
    let s = Settings(prompt: "private prompt", stream: true, terminalTool: true)
    let messages = (0..<5).map { Message(role: "user", content: "q\($0)", id: Int64($0)) }
    let (request, selected) = try planner.summaryInput(settings: s, history: messages)
    #expect(!request.terminalTool && !request.stream && !request.sendEffort && !request.prompt.contains("private prompt"))
    #expect(request.outputLimit == 1024)
    #expect(selected.count == 3)
    #expect(selected[1].content == "q1")
    #expect(selected.last?.content == "Summarize the preceding conversation for continuation.")
    #expect(throws: DuskError.shortHistory) { try planner.summaryInput(settings: s, history: Array(messages.prefix(3))) }
    var small = s
    small.autoLimit = 100
    small.outputLimit = 50
    #expect(throws: DuskError.contextFull) { try planner.summaryInput(settings: small, history: messages) }
    small.outputLimit = 2000
    small.autoLimit = 0
    #expect(try planner.summaryInput(settings: small, history: messages).settings.outputLimit == 1024)
}
