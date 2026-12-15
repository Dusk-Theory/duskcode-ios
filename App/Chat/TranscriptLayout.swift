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
    /// `live`: a turn of this chat is running, so the last question's steps belong to it.
    static func days(_ messages: [Message], live: Bool) -> [TranscriptDay] {
        let lastAnswer = messages.lastIndex { $0.role != "user" }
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
            let user = message.role == "user"
            let steps: [ActivityStep]
            if user {
                // An answer shows its turn's steps; a running turn shows them live.
                let unanswered = next == nil || next?.role == "user"
                steps = unanswered && !(live && next == nil) ? message.actions : []
            } else {
                steps = index > 0 && messages[index - 1].role == "user" ? messages[index - 1].actions : []
            }
            items.append(TranscriptItem(message: message, steps: steps, answered: user && next?.role == "assistant",
                                        lastAnswer: index == lastAnswer, joined: user && next?.role == "user"))
        }
        if !items.isEmpty { days.append(TranscriptDay(date: day, items: items)) }
        return days
    }
}
