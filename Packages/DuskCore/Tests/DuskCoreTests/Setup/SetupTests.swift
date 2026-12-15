import Testing
@testable import DuskCore

@Test func setupFlowSkipsTheCameraWithoutOne() {
    var facts = SetupFacts()
    #expect(SetupStep.flow(facts) == [.hello, .provider, .access, .notifications, .camera, .background])
    facts.hasCamera = false
    #expect(SetupStep.flow(facts) == [.hello, .provider, .access, .notifications, .background])
    #expect(SetupStep.notifications.next(facts) == .background && SetupStep.background.previous(facts) == .notifications)
    #expect(SetupStep.background.next(facts) == nil && SetupStep.hello.previous(facts) == nil)
    // On the camera page when the flow leaves it out: the next page and Back still work.
    #expect(SetupStep.camera.next(facts) == .background && SetupStep.camera.previous(facts) == .notifications)
}

@Test func setupIsOfferedOnceAndNotToConnectedUsers() {
    #expect(SetupStep.offered(completed: 0, connected: false))
    #expect(!SetupStep.offered(completed: 0, connected: true))
    #expect(!SetupStep.offered(completed: SetupStep.version, connected: false))
}

@Test func setupStepsAreDoneOnlyWhenNothingIsLeft() {
    var facts = SetupFacts()
    // A fresh install: only the pages that need nothing are done, so skipping leaves a working app.
    #expect(SetupStep.allCases.filter { $0.isDone(facts) } == [.hello])
    facts.connected = true
    facts.toolsEnabled = true
    facts.notifications = .denied
    facts.camera = .allowed
    facts.background = .allowed
    #expect(SetupStep.allCases.allSatisfy { $0.isDone(facts) })
    facts.background = .denied
    #expect(!SetupStep.background.isDone(facts))
}
