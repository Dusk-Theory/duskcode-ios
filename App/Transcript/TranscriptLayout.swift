// How the messages fall into rows: days, the user's bubbles, the answers with the steps of
// their turn, and steps left without an answer (a stopped or failed turn).
import DuskCore
import Foundation

/// When a message was written (`messages.created`, schema v5). Nil for rows older than v5:
/// those show no time and fall into an undated day.
func sentDate(_ message: Message) -> Date? {
    guard let created = message.created, created > 0 else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(created) / 1000)
}

/// One row of the transcript.
struct TranscriptItem: Identifiable {
    let message: Message
    /// For an answer, the steps of the turn it closes; for a question whose turn ended
    /// without an answer, that turn's steps.
    let steps: [ActivityStep]
    /// A question that has its answer.
    let answered: Bool
    /// The newest answer: the only one with a permanent action row.
    let lastAnswer: Bool
    /// The next row is a bubble of the same side, drawn close and without a tail.
    let joined: Bool

    var id: Int64 { message.id }
    var user: Bool { message.role == "user" }
}

/// The rows of one day; `date` nil when the messages carry no time.
struct TranscriptDay: Identifiable {
    let date: Date?
    let items: [TranscriptItem]

    /// The first message's id: unique even if a day comes back after another one.
    var id: Int64 { items.first?.message.id ?? 0 }
}

enum TranscriptLayout {
    /// `live`: a turn of this chat is running, so the steps of its prompts belong to it.
    static func days(_ messages: [Message], live: Bool) -> [TranscriptDay] {
        let lastAnswer = messages.lastIndex { $0.role == "assistant" }
        let trailing = turnStart(messages[...])
        var days: [TranscriptDay] = []
        var items: [TranscriptItem] = []
        var day: Date?
        let calendar = Calendar.current
        for (index, message) in messages.enumerated() {
            let start = sentDate(message).map { calendar.startOfDay(for: $0) }
            if let start, start != day {
                if !items.isEmpty { days.append(TranscriptDay(date: day, items: items)) }
                items = []
                day = start
            }
            let next = index + 1 < messages.count ? messages[index + 1] : nil
            let steps: [ActivityStep]
            var answered = false
            if message.role != "assistant" {
                // The answer of a prompt comes after the finished jobs and the agents' messages
                // that joined its turn, never after another question of the user's.
                let answer = messages[(index + 1)...].first { !$0.isMail }
                answered = answer?.role == "assistant"
                // An answer shows its turn's steps; a running turn shows them live.
                steps = answered || (live && index >= trailing) ? [] : message.actions
            } else {
                steps = messages[turnStart(messages[..<index])..<index].flatMap(\.actions)
            }
            let user = message.role == "user"
            items.append(TranscriptItem(message: message, steps: steps, answered: user && answered,
                                        lastAnswer: index == lastAnswer, joined: user && next?.role == "user"))
        }
        if !items.isEmpty { days.append(TranscriptDay(date: day, items: items)) }
        return days
    }

    /// Where the turn of the prompts that end `messages` starts: the user's last question
    /// after the last answer, else the first finished job after it, which began a turn of
    /// its own. Messages from there on belong to that turn, and so do their steps.
    static func turnStart(_ messages: ArraySlice<Message>) -> Int {
        let afterAnswer = (messages.lastIndex { $0.role == "assistant" }).map { $0 + 1 } ?? messages.startIndex
        return messages[afterAnswer...].lastIndex { $0.role == "user" } ?? afterAnswer
    }
}
