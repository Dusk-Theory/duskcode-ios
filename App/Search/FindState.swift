// Find in the chat: the query, the messages that hold it (`TextFold.matches`) and the
// current one. Moving to a match jumps to it by id and flashes it (`ChatNavigation`).
import DuskCore
import Observation

@MainActor @Observable
final class FindState {
    /// The find bar is shown.
    private(set) var open = false
    /// Bumped on every `show()`, so the field takes the focus again when already open.
    private(set) var focus = 0
    var query = ""
    /// Ids of the matching messages, oldest first.
    private(set) var matches: [Int64] = []
    /// The same ids, for the transcript's tint.
    private(set) var matched: Set<Int64> = []
    /// Index of the current match in `matches`.
    private(set) var index = 0

    var current: Int64? { matches.indices.contains(index) ? matches[index] : nil }

    func show() {
        open = true
        focus &+= 1
    }

    func close() {
        open = false
        query = ""
        matches = []
        matched = []
        index = 0
    }

    /// Match `query` against the transcript again. A new query starts at the newest match,
    /// where the reader most likely is; new messages keep the current match.
    func update(_ messages: [Message], queryChanged: Bool) {
        let kept = current
        matches = TextFold.matches(query, in: messages)
        matched = Set(matches)
        if !queryChanged, let kept, let at = matches.firstIndex(of: kept) {
            index = at
            return
        }
        index = max(0, matches.count - 1)
        if queryChanged { reveal() }
    }

    /// The match before (older) or after (newer) the current one, wrapping around.
    func step(_ offset: Int) {
        guard !matches.isEmpty else { return }
        index = (index + offset % matches.count + matches.count) % matches.count
        reveal()
    }

    private func reveal() {
        if let current { ChatNavigation.shared.jump(to: current) }
    }
}
