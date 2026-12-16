import Testing
@testable import DuskCore

@Test func aTurnEndRingsOnce() {
    var alerts = TurnAlerts()
    alerts.start("1")
    #expect(alerts.end(failed: false) == .done)
    #expect(alerts.end(failed: true) == nil)

    alerts.start("2")
    #expect(alerts.end(failed: true) == .failed)
    #expect(alerts.end(failed: false) == nil)
}

@Test func onlyATurnStartedHereRings() {
    var alerts = TurnAlerts()
    #expect(alerts.waiting(.approval, command: "7") == nil)
    #expect(alerts.end(failed: false) == nil)
}

@Test func eachWaitRingsOnce() {
    var alerts = TurnAlerts()
    alerts.start("1")
    #expect(alerts.waiting(nil, command: nil) == nil)
    #expect(alerts.waiting(.approval, command: "7") == .approval)
    // The same wait, seen on every state change.
    #expect(alerts.waiting(.approval, command: "7") == nil)
    // The next command waits too, with nothing seen between.
    #expect(alerts.waiting(.approval, command: "8") == .approval)
    #expect(alerts.waiting(.question, command: "8") == .question)
    // Running again, then the same command waits again: a new wait.
    #expect(alerts.waiting(nil, command: "8") == nil)
    #expect(alerts.waiting(.question, command: "8") == .question)
    // An end is not a wait.
    #expect(alerts.waiting(.done, command: "8") == nil)
    #expect(alerts.end(failed: false) == .done)
}

@Test func onScreenTheChatInFrontOnlySounds() {
    #expect(AlertPresentation.onScreen(sameChat: true, sound: true) == AlertPresentation(banner: false, sound: true))
    #expect(AlertPresentation.onScreen(sameChat: false, sound: true) == AlertPresentation(banner: true, sound: true))
    // Sound off: the chat in front shows nothing more, another chat only a banner.
    #expect(AlertPresentation.onScreen(sameChat: true, sound: false).isHidden)
    #expect(AlertPresentation.onScreen(sameChat: false, sound: false) == AlertPresentation(banner: true, sound: false))
}
