import Foundation
import Testing
@testable import DuskCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let now = Date(timeIntervalSince1970: 1_765_800_000) // 15 Dec 2025, 12:00 UTC

private func daysAgo(_ days: Double) -> Int64 { Int64((now.timeIntervalSince1970 - days * 86_400) * 1000) }

@Test func historySortsEveryChatIntoOneSection() {
    let projects = [Project(id: 1, name: "Äpp", path: "app", termux: false, note: ""),
                    Project(id: 2, name: "Empty", path: "e", termux: false, note: "")]
    let chats = [
        Chat(id: -1, title: "Scratch"),
        Chat(id: 9, title: "Pinned in project", project: 1, pinned: true, updated: daysAgo(40)),
        Chat(id: 8, title: "Today", updated: daysAgo(0)),
        Chat(id: 7, title: "In project", project: 1, updated: daysAgo(0)),
        Chat(id: 6, title: "Yesterday", updated: daysAgo(1)),
        Chat(id: 5, title: "Last week", updated: daysAgo(3)),
        Chat(id: 4, title: "Last month", updated: daysAgo(20)),
        Chat(id: 3, title: "Legacy"),
    ]
    let history = ChatHistory(chats: chats, projects: projects, now: now, calendar: utc)
    #expect(history.temporary.map(\.id) == [-1])
    #expect(history.pinned.map(\.id) == [9])
    #expect(history.projects.map { $0.chats.map(\.id) } == [[7], []])
    #expect(history.recent.map(\.period) == [.today, .yesterday, .week, .month, .older])
    #expect(history.recent.map { $0.chats.map(\.id) } == [[8], [6], [5], [4], [3]])

    let found = ChatHistory(chats: chats, projects: projects, filter: " app ", now: now, calendar: utc)
    #expect(found.temporary.isEmpty && found.recent.isEmpty)
    #expect(found.pinned.map(\.id) == [9] && found.projects.map(\.id) == [1])
    let scratch = ChatHistory(chats: chats, projects: projects, filter: "scratch", now: now, calendar: utc)
    #expect(scratch.isEmpty)
}
