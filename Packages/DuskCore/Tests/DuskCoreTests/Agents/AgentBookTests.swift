// The book of agents: names, the original's limits, the mail between threads, families,
// what survives a relaunch and the letters the transcript reads back.
import Foundation
import Testing
@testable import DuskCore

private func agent(_ id: String, chat: Int64 = 1, parent: String? = nil, status: AgentStatus = .working) -> AgentRecord {
    var record = AgentRecord(id: id, chat: chat, parent: parent, agent: "scout", depth: parent == nil ? 1 : 2,
                             task: "t", started: 0)
    record.status = status
    return record
}

private func mail(_ to: AgentRecipient, _ text: String, chat: Int64 = 1, wakes: Bool = true) -> AgentMail {
    AgentMail(to: to, chat: chat, from: nil, content: text, wakes: wakes)
}

@Test func anAgentsNameIsTheOriginalsWordAndHex() {
    // FNV-1a 64 of the id: the word from the seed, two hex digits from bits 24...31.
    let seed = AgentName.fnv1a(Array("thread-1".utf8))
    #expect(AgentName.fnv1a([]) == 0xcbf2_9ce4_8422_2325)
    let name = AgentName.of("thread-1")
    #expect(name == AgentName.words[Int(seed % 8)] + "-" + String(format: "%02x", Int((seed >> 24) & 0xff)))
    #expect(name == AgentName.of("thread-1") && name != AgentName.of("thread-2"))
    #expect(AgentRecord(id: "thread-1", chat: 1, parent: nil, agent: "g", depth: 1, task: "", started: 0).name == name)
}

@Test func theBookRefusesPastTheOriginalsLimits() {
    let book = AgentBook()
    #expect(book.refusal(chat: 1, asker: nil, limit: 8) == nil)
    for i in 0..<2 { book.open(agent("a\(i)"), first: "go") }
    #expect(book.refusal(chat: 1, asker: nil, limit: 2) == "2 agents are at work or waiting, the limit is 2; wait for "
        + "one to finish (its answer arrives as a message), give the task to one of them with `thread`, or do it yourself")
    for i in 2..<AgentBook.maxPerAsker { book.open(agent("a\(i)", status: .finished), first: "go") }
    #expect(book.refusal(chat: 1, asker: nil, limit: 32)?.hasPrefix("this thread has opened 16 agent threads") == true)
    // Another asker of the chat still may, until the chat has its 32.
    #expect(book.refusal(chat: 1, asker: "a0", limit: 32) == nil)
    for i in 0..<16 { book.open(agent("b\(i)", parent: "a0", status: .finished), first: "go") }
    #expect(book.refusal(chat: 1, asker: "a1", limit: 32)?.hasPrefix("this chat has 32 agents already") == true)
    #expect(book.refusal(chat: 2, asker: nil, limit: 32) == nil)
}

@Test func mailWaitsForItsReaderInOrder() {
    let book = AgentBook()
    book.post(mail(.chat(1), "one"))
    book.post(mail(.agent("x"), "for x"))
    book.post(mail(.chat(2), "stop report", chat: 2, wakes: false))
    book.post(mail(.chat(1), "two"))
    #expect(book.wakingChats == [1])
    #expect(book.hasMail(.chat(2)) && !book.hasMail(.chat(2), waking: true))
    #expect(book.take(.chat(1), limit: 1).map(\.content) == ["one"])
    #expect(book.take(.chat(1)).map(\.content) == ["two"])
    #expect(book.take(.chat(1)).isEmpty && book.wakingChats.isEmpty)
    book.drop("x")
    #expect(!book.hasMail(.agent("x")))
}

@Test func aFamilyIsTheAgentAndEveryoneBelowIt() {
    let book = AgentBook()
    for record in [agent("a"), agent("b", parent: "a"), agent("c", parent: "b"), agent("d"), agent("e", parent: "d")] {
        book.open(record, first: "go")
    }
    #expect(book.family("a").map(\.id) == ["a", "b", "c"])
    #expect(book.family("c").map(\.id) == ["c"])
    #expect(book.asked(by: "a", chat: 1, key: book.record("b")!.name.lowercased())?.id == "b")
    #expect(book.asked(by: nil, chat: 1, key: "b") == nil)
    book.forget(chat: 1)
    #expect(book.agents(chat: 1).isEmpty)
}

@Test func aRelaunchMarksWorkCutOffAndTellsTheChat() throws {
    let folder = TempFolder()
    let file = folder.url.appending(path: "agents.json")
    do {
        let book = AgentBook(file: file)
        book.open(agent("top"), first: "go")
        book.open(agent("below", parent: "top"), first: "go")
        book.open(agent("done", status: .finished), first: "go")
        book.open(agent("temp", chat: -1), first: "go")
        book.post(mail(.agent("below"), "more"))
        book.remember("top", [Message(role: "assistant", content: "half")])
        book.update("top", save: true) { $0.calls = 3 }
    }
    let book = AgentBook(file: file)
    #expect(book.agents(chat: 1).map(\.status) == [.interrupted, .interrupted, .finished])
    #expect(book.agents(chat: -1).isEmpty)
    #expect(book.history("top").map(\.content) == ["go", "half"] && book.record("top")?.calls == 3)
    // Only the chat hears it, once, without being woken; the agents' own mail is gone.
    let told = book.take(.chat(1))
    #expect(told.count == 1 && !told[0].wakes && told[0].content.hasSuffix(AgentLetter.interrupted))
    #expect(!book.hasMail(.agent("below")))
}

@Test func aLetterReadsBackItsSenderAndKind() {
    let header = AgentLetter.header(name: "Fable-3a", id: "t-1")
    #expect(header == "[message from Fable-3a, thread t-1]")
    #expect(AgentLetter.fromChat(4) == "[message from the chat that asked you, thread chat-4]")
    func read(_ body: String) -> AgentLetter.Read { AgentLetter.Read(AgentLetter.compose(header: header, body)) }
    #expect(read(AgentLetter.finished("All good")) == AgentLetter.Read(name: "Fable-3a", kind: .finished, body: "All good"))
    #expect(read(AgentLetter.finished(" ")).body == "(no answer)")
    #expect(read(AgentLetter.failed("timeout")).kind == .failed && read(AgentLetter.failed("timeout")).body == "timeout")
    #expect(read(AgentLetter.stopped("half")) == AgentLetter.Read(name: "Fable-3a", kind: .stopped, body: "half"))
    #expect(read(AgentLetter.stoppedBeforeStart).kind == .stopped && read(AgentLetter.stoppedBeforeStart).body.isEmpty)
    #expect(read("halfway there") == AgentLetter.Read(name: "Fable-3a", kind: .message, body: "halfway there"))
    #expect(AgentLetter.Read("plain") == AgentLetter.Read(name: "", kind: .message, body: "plain"))
}

@Test func ambiguousAgentNamesRequireExactThreadIDs() throws {
    var seen = [String: AgentRecord]()
    for i in 0...2048 {
        let current = agent("thread-\(i)")
        if let prior = seen[current.name] {
            let book = AgentBook()
            book.open(prior, first: "one")
            book.open(current, first: "two")
            #expect(book.asked(by: nil, chat: 1, key: current.name) == nil)
            #expect(book.asked(by: nil, chat: 1, key: current.id)?.id == current.id)
            return
        }
        seen[current.name] = current
    }
    Issue.record("Expected a short-name collision")
}
