import DuskCore
import Testing
import UserNotifications
@testable import DuskCode

/// Inspect local requests without registering a delegate or posting to the device.
@MainActor
struct AgentNotificationTests {
    @Test func progressIsSilentUntilTheAgentNeedsHelp() {
        var run = RunProgress(id: "test", step: 1)
        let progress = AgentRuns.notification("Working", run: run, sound: true)
        #expect(progress.content.interruptionLevel == .passive)
        #expect(progress.content.sound == nil)
        #expect(progress.content.userInfo[AgentRuns.alertKey] == nil)

        run.waiting = .approval
        let waiting = AgentRuns.notification("Waiting", run: run, sound: true, alert: .approval, chat: 4)
        #expect(waiting.identifier == progress.identifier)
        #expect(waiting.content.interruptionLevel == .active)
        #expect(waiting.content.sound != nil)
        #expect(waiting.content.categoryIdentifier == AgentRuns.category)
        #expect(waiting.content.userInfo["run"] as? String == run.id)
        #expect(waiting.content.userInfo[AgentRuns.alertKey] as? String == "approval")
        #expect(waiting.content.userInfo[AgentRuns.chatKey] as? Int64 == 4)
    }

    @Test func outcomeSoundsWithoutOfferingStop() {
        let result = AgentRuns.notification("Finished", run: nil, sound: true, alert: .done, chat: 2)
        #expect(result.content.interruptionLevel == .active)
        #expect(result.content.sound != nil)
        #expect(result.content.categoryIdentifier.isEmpty)
        #expect(result.content.userInfo["run"] == nil)
        #expect(result.trigger == nil)
    }

    @Test func soundOffKeepsTheAlertButNotItsSound() {
        let waiting = AgentRuns.notification("Waiting", run: RunProgress(id: "r", waiting: .question), sound: false,
                                             alert: .question)
        #expect(waiting.content.interruptionLevel == .active)
        #expect(waiting.content.sound == nil)
        let result = AgentRuns.notification("Failed", run: nil, sound: false, alert: .failed)
        #expect(result.content.sound == nil)
    }

    @Test func eachAlertHasItsOwnWords() {
        let words = TurnAlert.allCases.map(AgentRuns.text)
        #expect(Set(words).count == TurnAlert.allCases.count)
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("agent_") })
    }

    @Test func onScreenTheChatInFrontOnlySounds() {
        #expect(NotificationRelay.options(.onScreen(sameChat: true, sound: true)) == [.sound])
        #expect(NotificationRelay.options(.onScreen(sameChat: false, sound: true)) == [.banner, .list, .sound])
        #expect(NotificationRelay.options(.onScreen(sameChat: false, sound: false)) == [.banner, .list])
        #expect(NotificationRelay.options(.onScreen(sameChat: true, sound: false)).isEmpty)
    }
}
