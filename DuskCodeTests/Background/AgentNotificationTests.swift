import Testing
import UserNotifications
@testable import DuskCode

/// Inspect local requests without registering a delegate or posting to the device.
@MainActor
struct AgentNotificationTests {
    @Test func progressIsSilentUntilTheAgentNeedsHelp() {
        var run = RunProgress(id: "test", step: 1)
        let progress = AgentRuns.notification("Working", run: run)
        #expect(progress.content.interruptionLevel == .passive)
        #expect(progress.content.sound == nil)

        run.waiting = true
        let waiting = AgentRuns.notification("Waiting", run: run)
        #expect(waiting.identifier == progress.identifier)
        #expect(waiting.content.interruptionLevel == .active)
        #expect(waiting.content.sound != nil)
        #expect(waiting.content.categoryIdentifier == AgentRuns.category)
        #expect(waiting.content.userInfo["run"] as? String == run.id)
    }

    @Test func outcomeSoundsWithoutOfferingStop() {
        let result = AgentRuns.notification("Finished", run: nil)
        #expect(result.content.interruptionLevel == .active)
        #expect(result.content.sound != nil)
        #expect(result.content.categoryIdentifier.isEmpty)
        #expect(result.content.userInfo.isEmpty)
        #expect(result.trigger == nil)
    }
}
