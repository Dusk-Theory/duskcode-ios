// A turn as the transcript tells it: the notes the model wrote between its tool calls and
// the groups of steps they lead, in order, then the answer (the original's transcript log,
// where a new text item starts after any tool call). While the turn runs the text being
// written is a note until it reads as the answer; from then on everything before it folds
// into the one "Worked for" row.
import Foundation

/// One part of a turn, in order.
public enum TurnPart: Equatable, Sendable {
    /// Text the model wrote before a group of tool calls.
    case note(String)
    /// Calls that ran with no text between them. Empty only for a group whose first call
    /// is still in flight (`TurnParts.current`).
    case steps([ActivityStep])
}

/// What a group of steps, or the running turn, is doing, as its heading says it.
public enum StepTitle: Equatable, Sendable {
    /// The model's own words for the call (`CallDescription`).
    case described(String)
    /// A phrase of the tool, as a key of the app's Activity table (`ToolPhrase`).
    case phrase(String)
}

/// The words of the running turn's live row.
public enum LiveWords: Equatable, Sendable {
    /// A call is in flight: what it does.
    case step(StepTitle)
    /// Text is being written.
    case writing
    /// Nothing runs and nothing is written yet; the reasoning's latest title when the
    /// provider streams one.
    case thinking(String?)
    /// The chat answered and waits for this many of its agents (the original's "agents at work").
    case agents(Int)
}

public struct TurnParts: Equatable, Sendable {
    /// Notes and groups of the finished steps, with the call in flight at the end.
    public var parts: [TurnPart]
    /// The call in flight (waiting for the user, or running), not yet a stored step; it
    /// belongs to the last group.
    public var current: Command?
    /// Text being written now: a note until `folded`, then the answer.
    public var writing: String
    /// The text being written reads as the answer: every part before it folds away.
    public var folded: Bool

    /// The parts of a finished turn from its steps. A step with a note starts a new group
    /// after that note. Rows written before notes were kept have none, so an old turn is
    /// one group, its notes inside the stored answer as they always were. A subagent's
    /// calls join the group they fall in: their notes are the agent's, not the chat's.
    public init(steps: [ActivityStep]) {
        self.init(steps: steps, current: nil, writing: "")
    }

    /// The parts of a running turn: its stored `steps`, the call in flight and the text
    /// being written since the last call.
    public init(steps: [ActivityStep], current: Command?, writing: String) {
        var parts: [TurnPart] = []
        for step in steps {
            let note = step.agent == nil ? step.note.flatMap { $0.isBlank ? nil : $0 } : nil
            if let note { parts.append(.note(note)) }
            if note == nil, case var .steps(group)? = parts.last {
                group.append(step)
                parts[parts.count - 1] = .steps(group)
            } else {
                parts.append(.steps([step]))
            }
        }
        if let current, current.agent == nil, let note = current.note, !note.isBlank {
            parts += [.note(note), .steps([])]
        } else if current != nil, !Self.endsInGroup(parts) {
            parts.append(.steps([]))
        }
        self.parts = parts
        self.current = current
        self.writing = writing
        folded = Self.isAnswer(writing, ended: false, calls: false)
    }

    /// Whether text of a reply counts as the answer. The provider cannot know early that
    /// a reply is the last: text that ended in tool calls is a note; text of a reply that
    /// ended without them is the answer; while it streams it reads as the answer once it
    /// is longer than one line (it has a line break, or more than `oneLine` characters).
    public static func isAnswer(_ text: String, ended: Bool, calls: Bool) -> Bool {
        if calls { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if ended { return true }
        return trimmed.contains(where: \.isNewline) || trimmed.count > oneLine
    }

    /// About one line of text on a phone.
    public static let oneLine = 160

    /// The heading of a group: what its latest call (`current` when in flight) does.
    public static func title(_ steps: [ActivityStep], current: Command? = nil) -> StepTitle? {
        if let current { return title(current) }
        guard let last = steps.last else { return nil }
        return last.description.map(StepTitle.described) ?? .phrase(ToolPhrase.key(last))
    }

    public static func title(_ command: Command) -> StepTitle {
        command.description.map(StepTitle.described) ?? .phrase(ToolPhrase.key(command))
    }

    /// The live row's words: the call in flight, else writing, else the agents the turn
    /// waits for (`agentsAtWork`), else thinking.
    public func words(thought: String?, agentsAtWork: Int = 0) -> LiveWords {
        if let current { return .step(Self.title(current)) }
        if !writing.isEmpty { return .writing }
        if agentsAtWork > 0 { return .agents(agentsAtWork) }
        return .thinking(thought)
    }

    private static func endsInGroup(_ parts: [TurnPart]) -> Bool {
        if case .steps? = parts.last { return true }
        return false
    }
}
