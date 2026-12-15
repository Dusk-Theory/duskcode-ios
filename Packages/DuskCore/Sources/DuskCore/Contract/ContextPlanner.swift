import Foundation

/// Token counting with the o200k_base BPE vocabulary (`context::count`, tiktoken's
/// `encode_ordinary`: special tokens are plain text).
public protocol TokenCounter: Sendable {
    func count(_ text: String) -> Int
}

/// Result of planning one request.
public struct ContextPlan: Sendable, Equatable {
    public var usage: Usage
    /// One flag per history message: true = sent.
    public var keep: [Bool]
    /// System prompt with project instructions and chat notes appended.
    public var prompt: String

    public init(usage: Usage, keep: [Bool], prompt: String) {
        self.usage = usage
        self.keep = keep
        self.prompt = prompt
    }
}

/// Context estimation.
public protocol ContextPlanner: Sendable {
    /// Splits history into exchanges (a user message and what
    /// follows), always keeps pinned exchanges, then keeps the newest ones while the policy
    /// allows (`turns`) and the total stays under the threshold share of the window.
    /// `usage.live` is left 0; `draft` is the token count of the text being typed.
    /// `usage.tools` counts `ChatProvider.tools` when `remote` and the terminal tool is on.
    func plan(settings: Settings, remote: Bool, history: [Message], project: Project?,
              policy: Policy, draft: Int) -> ContextPlan

    /// The tool-free request that summarizes everything
    /// before the last three user turns. Throws `dusk.short_history` or `dusk.context_full`.
    func summaryInput(settings: Settings, history: [Message]) throws -> (settings: Settings, history: [Message])

    /// Context window of a known model family (`windows::known_window`).
    func knownWindow(model: String) -> Int?

    /// The window a provider names in a "context too long" error (`windows::refused_window`).
    func refusedWindow(message: String) -> Int?
}
