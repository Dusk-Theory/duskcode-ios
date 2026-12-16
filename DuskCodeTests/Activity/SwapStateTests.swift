// The swap of words in a row (`SwapState`), the light of "Thinking" and the live row's clock.
import Foundation
import Testing
@testable import DuskCode

private let start = Date(timeIntervalSinceReferenceDate: 1000)

private func at(_ ms: Double) -> Date { start.addingTimeInterval(ms / 1000) }

@Test func theFirstWordsAndTheSameWordsAgainStandWithoutASwap() {
    var swap = SwapState("Thinking")
    swap.show("Thinking", at: start, still: false)
    #expect(swap.going == nil && !swap.running(at: start))
    let frame = swap.frame(at: start)
    #expect(frame.old == nil && frame.new == 1 && frame.width == nil)
}

@Test func newWordsSwapInTheRoomBetweenTheTwoWidths() throws {
    var swap = SwapState("Thinking")
    swap.measured(50, of: "Thinking")
    swap.show("Searching the project", at: start, still: false)
    let first = swap.frame(at: start)
    #expect(first.old?.value == "Thinking" && first.old?.strength == 1)
    #expect(first.new == 0 && first.width == 50 && first.below == SwapState<String>.travel)
    swap.measured(130, of: "Searching the project")
    let middle = swap.frame(at: at(100))
    let width = try #require(middle.width)
    #expect(width > 50 && width < 130)
    // The old words are gone by 45% of the swap; the new ones show from 30%.
    #expect(swap.frame(at: at(90)).old?.strength == 0)
    #expect(swap.frame(at: at(60)).new == 0 && swap.frame(at: at(70)).new > 0)
    #expect(swap.running(at: at(199)) && !swap.running(at: at(201)))
    swap.settle(at: at(201))
    let end = swap.frame(at: at(201))
    #expect(swap.going == nil && end.old == nil && end.new == 1 && end.width == nil)
}

@Test func aSwapNeverShowsBothWordsStrongAtOnce() {
    var swap = SwapState("old")
    swap.measured(50, of: "old")
    swap.show("new", at: start, still: false)
    swap.measured(130, of: "new")
    for step in 1..<20 {
        let frame = swap.frame(at: at(Double(step) * 10))
        let old = frame.old?.strength ?? 0
        #expect(min(old, frame.new) <= 0.25, "\(old) and \(frame.new) at once")
        #expect(frame.risen <= SwapState<String>.travel && frame.below <= SwapState<String>.travel)
    }
}

@Test func wordsThatComeMidSwapTakeOverAndNothingQueues() {
    var swap = SwapState("Thinking")
    swap.measured(50, of: "Thinking")
    swap.show("Reading a file", at: start, still: false)
    // The third words come before the second ever showed: those go out from nothing,
    // and the first are not seen again.
    swap.show("Writing", at: at(20), still: false)
    let frame = swap.frame(at: at(20))
    #expect(frame.old?.value == "Reading a file" && frame.old?.strength == 0)
    #expect(frame.width == 50, "the room is still the first words'")
    #expect(swap.now == "Writing")
    #expect(!swap.running(at: at(220)))
    // A late measurement of words already replaced changes nothing.
    swap.measured(99, of: "Reading a file")
    #expect(swap.width == nil)
}

@Test func underReduceMotionTheNewWordsSimplyStand() {
    var swap = SwapState("Thinking")
    swap.show("Writing", at: start, still: true)
    let frame = swap.frame(at: start)
    #expect(swap.now == "Writing" && swap.going == nil && frame.old == nil && frame.new == 1)
}

@Test func theLightCrossesTheWordAndLeavesItDarkAtBothEnds() {
    #expect(ShimmerLight.near(count: 8, phase: 0).allSatisfy { $0 < 0.01 })
    #expect(ShimmerLight.near(count: 8, phase: 0.9).allSatisfy { $0 < 0.01 })
    let middle = ShimmerLight.near(count: 8, phase: ShimmerLight.travel / 2)
    #expect(middle[3] > 0.8 || middle[4] > 0.8)
    #expect(middle[0] < middle[3])
}
