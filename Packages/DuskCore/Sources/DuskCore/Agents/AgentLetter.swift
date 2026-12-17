// The words agents and their askers exchange, as the original's mail (runtime/agent/messages
// /mail.rs `report`, runtime/thread/context `[message from …]`): what an agent's end tells
// the thread that asked it, and the header that says who wrote a message. A message from an
// agent is stored in its chat with role `Message.agent` and read back here for the screen.
import Foundation

/// Who a message between agents is for.
public enum AgentRecipient: Codable, Sendable, Equatable, Hashable {
    case chat(Int64)
    case agent(String)
}

/// A message waiting for its reader: an agent's report or note to its asker, or more work
/// for an agent.
struct AgentMail: Codable, Sendable, Equatable {
    var to: AgentRecipient
    /// The chat the agents belong to.
    var chat: Int64
    /// The agent that wrote it; nil when the chat did.
    var from: String?
    /// The words, header included.
    var content: String
    /// It starts a turn for an idle reader. A stop's report waits for the next one instead,
    /// so a stopped chat is not started again by its own agents.
    var wakes: Bool
}

public enum AgentLetter {
    /// What an asker reads at the top of a message from agent `name` with thread `id`.
    static func header(name: String, id: String) -> String {
        "[message from \(name), thread \(id)]"
    }

    /// What an agent reads at the top of a message from the chat that asked it.
    static func fromChat(_ chat: Int64) -> String {
        "[message from the chat that asked you, thread chat-\(chat)]"
    }

    static func finished(_ answer: String) -> String { "finished:\n" + (answer.isBlank ? "(no answer)" : answer) }
    static func failed(_ reason: String) -> String { "failed: " + (reason.isBlank ? "no reason given" : reason) }
    static func stopped(_ soFar: String) -> String {
        "was stopped before it finished; so far:\n" + (soFar.isBlank ? "(no answer yet)" : soFar)
    }
    static let stoppedBeforeStart = "was stopped before it started"
    static let interrupted = "was stopped before it finished: the app stopped while it worked. Its effects are unknown; "
        + "it was not restarted."

    /// A message as its reader gets it.
    static func compose(header: String, _ body: String) -> String { header + "\n" + body }

    /// A message from an agent as the transcript shows it.
    public struct Read: Sendable, Equatable {
        /// The agent's name; empty when the text has no header.
        public var name: String
        public var kind: Kind
        /// What follows the kind's words.
        public var body: String

        public enum Kind: Sendable, Equatable {
            case finished, failed, stopped, message
        }

        public init(name: String, kind: Kind, body: String) {
            self.name = name
            self.kind = kind
            self.body = body
        }

        public init(_ content: String) {
            let (first, rest) = content.firstIndex(of: "\n")
                .map { (String(content[..<$0]), String(content[content.index(after: $0)...])) } ?? (content, "")
            let prefix = "[message from "
            guard first.hasPrefix(prefix), first.hasSuffix("]"), let comma = first.range(of: ", thread ", options: .backwards) else {
                (name, kind, body) = ("", .message, content)
                return
            }
            name = String(first[first.index(first.startIndex, offsetBy: prefix.count)..<comma.lowerBound])
            if rest.hasPrefix("finished:\n") {
                (kind, body) = (.finished, String(rest.dropFirst("finished:\n".count)))
            } else if rest.hasPrefix("failed: ") {
                (kind, body) = (.failed, String(rest.dropFirst("failed: ".count)))
            } else if rest.hasPrefix("was stopped") {
                let cut = rest.firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex
                (kind, body) = (.stopped, String(rest[cut...]))
            } else {
                (kind, body) = (.message, rest)
            }
        }
    }
}
