// A turn as notes and groups of steps, and when the text being written folds them away.
import Foundation
import Testing
@testable import DuskCore

private func step(_ command: String, note: String? = nil, description: String? = nil, agent: String? = nil) -> ActivityStep {
    ActivityStep(command: command, path: "", output: "", stopped: false, agent: agent, description: description, note: note)
}

@Test func anOldTurnIsOneGroup() {
    let steps = [step("ls"), step("cat a")]
    #expect(TurnParts(steps: steps).parts == [.steps(steps)])
    #expect(TurnParts(steps: []).parts.isEmpty)
}

@Test func aNoteStartsAGroupAfterIt() {
    let a = step("ls", note: "Checking the layout.")
    let b = step("cat a")
    let c = step("cat b", note: "Now the config.")
    let blank = step("pwd", note: "  \n")
    #expect(TurnParts(steps: [a, b, c, blank]).parts
        == [.note("Checking the layout."), .steps([a, b]), .note("Now the config."), .steps([c, blank])])
}

@Test func anAgentsCallsStayInTheGroupTheyServe() {
    let ask = step("Ask helper", note: "Asking for help.")
    let inner = step("ls", note: "agent prose", agent: "helper")
    #expect(TurnParts(steps: [ask, inner]).parts == [.note("Asking for help."), .steps([ask, inner])])
}

@Test func theCallInFlightJoinsOrStartsAGroup() {
    let done = step("ls", note: "First.")
    let next = Command(id: 2, text: "cat a", server: "s", timeout: 5, note: "Then the file.")
    let live = TurnParts(steps: [done], current: next, writing: "")
    #expect(live.parts == [.note("First."), .steps([done]), .note("Then the file."), .steps([])])
    let same = Command(id: 3, text: "cat b", server: "s", timeout: 5, position: 2)
    #expect(TurnParts(steps: [done], current: same, writing: "").parts == [.note("First."), .steps([done])])
    let first = Command(id: 4, text: "ls", server: "s", timeout: 5)
    #expect(TurnParts(steps: [], current: first, writing: "").parts == [.steps([])])
}

@Test func textReadsAsTheAnswerOnceItIsLongerThanOneLine() {
    #expect(!TurnParts.isAnswer("Checking the layout.", ended: false, calls: false))
    #expect(TurnParts.isAnswer("Done.\nChanged", ended: false, calls: false))
    #expect(!TurnParts.isAnswer("Done.\n", ended: false, calls: false), "a trailing break is still one line")
    #expect(TurnParts.isAnswer(String(repeating: "a", count: TurnParts.oneLine + 1), ended: false, calls: false))
    #expect(!TurnParts.isAnswer(String(repeating: "a", count: TurnParts.oneLine), ended: false, calls: false))
    // A reply that ended without calls is the answer however short; one with calls never.
    #expect(TurnParts.isAnswer("Done.", ended: true, calls: false))
    #expect(!TurnParts.isAnswer("Done.\nLong\nlong", ended: true, calls: true))
    #expect(!TurnParts.isAnswer(" \n ", ended: true, calls: false))
}

@Test func theFoldFollowsTheTextBeingWritten() {
    let done = step("ls", note: "First.")
    #expect(!TurnParts(steps: [done], current: nil, writing: "Now the").folded)
    #expect(TurnParts(steps: [done], current: nil, writing: "All done.\n\n- ").folded)
    // Calls came after all: the text went with the call as its note, and nothing folds.
    let call = Command(id: 2, text: "cat a", server: "s", timeout: 5, note: "All done.\n\n- ")
    #expect(!TurnParts(steps: [done], current: call, writing: "").folded)
}

@Test func headingsAndLiveWordsSayWhatRuns() {
    let described = step("ls", description: "List the project files")
    let plain = step("cat a")
    #expect(TurnParts.title([plain, described]) == .described("List the project files"))
    #expect(TurnParts.title([described, plain]) == .phrase(ToolPhrase.key(plain)))
    #expect(TurnParts.title([]) == nil)
    let running = Command(id: 1, text: "ls", server: "s", timeout: 5, description: "List files")
    #expect(TurnParts.title([described], current: running) == .described("List files"))

    #expect(TurnParts(steps: [], current: running, writing: "").words(thought: "x") == .step(.described("List files")))
    #expect(TurnParts(steps: [], current: nil, writing: "Hi").words(thought: "x") == .writing)
    #expect(TurnParts(steps: [], current: nil, writing: "").words(thought: "Planning") == .thinking("Planning"))
    #expect(TurnParts(steps: [], current: nil, writing: "").words(thought: nil) == .thinking(nil))
    #expect(TurnParts(steps: [], current: nil, writing: "").words(thought: "x", agentsAtWork: 2) == .agents(2))
    #expect(TurnParts(steps: [], current: nil, writing: "Hi").words(thought: nil, agentsAtWork: 2) == .writing)
}
