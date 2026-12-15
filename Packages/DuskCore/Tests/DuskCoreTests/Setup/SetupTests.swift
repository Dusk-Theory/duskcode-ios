import Testing
@testable import DuskCore

@Test func setupFlowSkipsCameraAndAShellUnlessTheyApply() {
    var facts = SetupFacts()
    #expect(SetupStep.flow(facts) == [.hello, .provider, .access, .notifications, .camera, .background, .environment])
    facts.hasCamera = false
    facts.wantsAShell = true
    #expect(SetupStep.flow(facts) == [.hello, .provider, .access, .notifications, .background, .environment, .aShell])
    #expect(SetupStep.notifications.next(facts) == .background && SetupStep.background.previous(facts) == .notifications)
    #expect(SetupStep.aShell.next(facts) == nil && SetupStep.hello.previous(facts) == nil)
    // a-Shell turned off while on its page: nothing comes after it, and Back still works.
    facts.wantsAShell = false
    #expect(SetupStep.aShell.next(facts) == nil && SetupStep.aShell.previous(facts) == .environment)
    #expect(SetupStep.environment.next(facts) == nil)
}

@Test func setupIsOfferedOnceAndNotToConnectedUsers() {
    #expect(SetupStep.offered(completed: 0, connected: false))
    #expect(!SetupStep.offered(completed: 0, connected: true))
    #expect(!SetupStep.offered(completed: SetupStep.version, connected: false))
}

@Test func setupStepsAreDoneOnlyWhenNothingIsLeft() {
    var facts = SetupFacts()
    // A fresh install: only the pages that need nothing are done, so skipping leaves a working app.
    #expect(SetupStep.allCases.filter { $0.isDone(facts) } == [.hello, .environment])
    facts.connected = true
    facts.toolsEnabled = true
    facts.notifications = .denied
    facts.camera = .allowed
    facts.background = .allowed
    #expect(SetupStep.allCases.filter { !$0.isDone(facts) } == [.aShell])
    facts.background = .denied
    #expect(!SetupStep.background.isDone(facts))
    facts.aShell = AShellFacts(installed: true, shortcutsInstalled: true, verdict: .ready)
    #expect(SetupStep.aShell.isDone(facts))
    facts.aShell.shortcutsInstalled = false
    #expect(!SetupStep.aShell.isDone(facts))
}

@Test func aShellPartsFollowTheProbe() {
    let parts = { (facts: AShellFacts) in AShellFacts.Part.allCases.map { facts.state($0) } }
    #expect(parts(AShellFacts()) == [.missing, .missing, .unknown, .unknown])
    #expect(parts(AShellFacts(installed: true, shortcutsInstalled: true, verdict: .shortcutFailed("")))
        == [.ok, .ok, .missing, .unknown])
    #expect(parts(AShellFacts(installed: true, shortcutsInstalled: true, verdict: .bookmarkMissing))
        == [.ok, .ok, .ok, .missing])
    #expect(parts(AShellFacts(installed: true, shortcutsInstalled: true, verdict: .ready)) == [.ok, .ok, .ok, .ok])
    #expect(parts(AShellFacts(installed: true, shortcutsInstalled: true, verdict: .timedOut))
        == [.ok, .ok, .unknown, .unknown])
}

@Test func probeVerdictComesAsSoonAsTheEvidenceDoes() {
    typealias Seen = ProbeVerdict.Observation
    #expect(ProbeVerdict.judge(Seen(elapsed: 5)) == nil)
    #expect(ProbeVerdict.judge(Seen(elapsed: ProbeVerdict.timeout)) == .timedOut)
    #expect(ProbeVerdict.judge(Seen(callback: .failed("No shortcut"), elapsed: 1)) == .shortcutFailed("No shortcut"))
    #expect(ProbeVerdict.judge(Seen(callback: .cancelled, elapsed: 1)) == .cancelled)
    // The Shortcut came back but no status file: wait the grace period, then blame the bookmark.
    #expect(ProbeVerdict.judge(Seen(callback: .finished, sinceCallback: 1, elapsed: 4)) == nil)
    #expect(ProbeVerdict.judge(Seen(callback: .finished, sinceCallback: ProbeVerdict.grace, elapsed: 6)) == .bookmarkMissing)
    // The status file wins over any callback.
    #expect(ProbeVerdict.judge(Seen(callback: .failed("x"), exitStatus: 0, outputMatches: true)) == .ready)
    #expect(ProbeVerdict.judge(Seen(exitStatus: 0, outputMatches: false)) == .wrongOutput)
    #expect(ProbeVerdict.judge(Seen(exitStatus: 1, outputMatches: true)) == .wrongOutput)
}
