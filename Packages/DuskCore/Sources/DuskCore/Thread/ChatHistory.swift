// The chat history as the drawer shows it, as the original's sidebar sorts it
// (columns/sidebar): temporary chats, pinned chats, projects with their chats, then the
// other chats by day.
import Foundation

/// The sections of the chat history. Every chat appears once: a temporary chat under
/// Temporary, a pinned one under Pinned, any other under its project or, without one, under
/// the period of its last use. Chats keep the order of `Snapshot.chats`.
public struct ChatHistory: Equatable, Sendable {
    /// How long ago a chat was last used. A chat from before v5 has no time: `older`.
    public enum Period: String, Sendable, CaseIterable {
        case today, yesterday, week, month, older
    }

    public struct ProjectChats: Equatable, Sendable, Identifiable {
        public var project: Project
        public var chats: [Chat]
        public var id: Int64 { project.id }
    }

    public struct PeriodChats: Equatable, Sendable, Identifiable {
        public var period: Period
        public var chats: [Chat]
        public var id: Period { period }
    }

    public var temporary: [Chat] = []
    public var pinned: [Chat] = []
    /// Every project, with or without chats; with a filter only those that match.
    public var projects: [ProjectChats] = []
    /// Chats outside projects by period, empty periods left out.
    public var recent: [PeriodChats] = []

    /// `filter` keeps chats whose title or project name contains it, ignoring case and
    /// diacritics; temporary chats never show up in a search.
    public init(chats: [Chat], projects: [Project], filter: String = "", now: Date, calendar: Calendar = .current) {
        let words = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func matches(_ text: String) -> Bool { text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        let kept = words.isEmpty ? chats : chats.filter {
            !$0.temporary && (matches($0.title) || $0.project.flatMap { names[$0] }.map(matches) == true)
        }
        temporary = kept.filter(\.temporary)
        let saved = kept.filter { !$0.temporary }
        pinned = saved.filter(\.pinned)
        let unpinned = saved.filter { !$0.pinned }
        self.projects = projects.compactMap { project in
            let chats = unpinned.filter { $0.project == project.id }
            return words.isEmpty || !chats.isEmpty || matches(project.name) ? ProjectChats(project: project, chats: chats) : nil
        }
        let loose = unpinned.filter { $0.project.flatMap { names[$0] } == nil }
        recent = Period.allCases.compactMap { period in
            let chats = loose.filter { Self.period(of: $0, now: now, calendar: calendar) == period }
            return chats.isEmpty ? nil : PeriodChats(period: period, chats: chats)
        }
    }

    /// The period a chat was last used in, counted in calendar days.
    static func period(of chat: Chat, now: Date, calendar: Calendar) -> Period {
        guard let updated = chat.updated else { return .older }
        let date = Date(timeIntervalSince1970: Double(updated) / 1000)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? .max
        switch days {
        case ..<1: return .today
        case 1: return .yesterday
        case 2..<7: return .week
        case 7..<30: return .month
        default: return .older
        }
    }

    /// Nothing to show.
    public var isEmpty: Bool { temporary.isEmpty && pinned.isEmpty && projects.isEmpty && recent.isEmpty }
}
