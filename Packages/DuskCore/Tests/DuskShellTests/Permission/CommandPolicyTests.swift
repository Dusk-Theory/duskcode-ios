import Testing
@testable import DuskShell

private let modes = CommandMode.allCases
private let bools = [false, true]

private func outcome(_ command: String = "make", _ code: Int? = 0, _ output: String = "ok") -> CommandOutcome {
    CommandOutcome(command: command, code: code, output: output)
}

/// The rules as CommandGate wrote them before the extraction, kept verbatim as the
/// reference the policy must match.
private enum Legacy {
    /// `update` before the checkpoint: nil means it went on to run the command; otherwise
    /// whether it called `requireReview` before returning nil.
    static func update(mode: CommandMode, manual: Bool, untrusted: Bool) -> (stopped: Bool, review: Bool) {
        if mode == .ask || manual { return (true, false) }
        if untrusted { return (true, true) }
        return (false, false)
    }

    static func shares(mode: CommandMode) -> Bool { !(mode != .bypass) }

    static func needsApproval(mode: CommandMode, manual: Bool, reviewed: Bool) -> Bool {
        mode == .ask || manual || (mode == .run && reviewed)
    }

    static func checkpoint(previous: CommandOutcome?, result: CommandOutcome?, repeats: Int, step: Int64, steps: Int,
                           extended: Bool, text: String) -> (repeats: Int, pause: CommandPause?) {
        var repeats = repeats
        if let result {
            let same = previous.map {
                $0.command == result.command && $0.code == result.code && (result.code != 0 || $0.output == result.output)
            } ?? false
            repeats = same ? repeats + 1 : 1
        }
        if !extended, steps > 0, step > Int64(steps) { return (repeats, .checkpoint) }
        if let result, text == result.command, repeats >= (result.code == 0 ? 6 : 3) { return (repeats, .repeatPause) }
        return (repeats, nil)
    }
}

@Suite struct CommandPolicyRules {
    @Test func oneApprovalCoversTheCommandAndItsOutputOnlyInTheRightTurn() {
        for mode in modes {
            let policy = CommandPolicy(mode: mode)
            let current = CommandFacts(markedForReview: true, matchesTurn: true)
            let stale = CommandFacts(markedForReview: false, matchesTurn: false)
            #expect(policy.admit(current, approved: true) == .allow)
            #expect(policy.share(approved: true) == .allow)
            #expect(policy.admit(stale, approved: true) == .review)
            #expect(policy.admit(current) == .ask)
        }
    }

    @Test func askModeRunsNothingByItself() {
        let policy = CommandPolicy(mode: .ask)
        for marked in bools {
            for matches in bools {
                #expect(policy.admit(CommandFacts(markedForReview: marked, matchesTurn: matches)) == .ask)
            }
        }
        #expect(policy.share() == .ask)
        #expect(policy.needsApproval(markedForReview: false, hasResult: false))
    }

    @Test func runAndBypassRunOnlyCommandsOfTheTurn() {
        for mode in [CommandMode.run, .bypass] {
            let policy = CommandPolicy(mode: mode)
            #expect(policy.admit(CommandFacts(markedForReview: false, matchesTurn: true)) == .allow)
            #expect(policy.admit(CommandFacts(markedForReview: false, matchesTurn: false)) == .review)
            #expect(policy.admit(CommandFacts(markedForReview: true, matchesTurn: true)) == .ask)
        }
    }

    @Test func onlyBypassSharesOutputWithoutAsking() {
        #expect(CommandPolicy(mode: .run).share() == .ask)
        #expect(CommandPolicy(mode: .bypass).share() == .allow)
        #expect(CommandPolicy(mode: .run).needsApproval(markedForReview: false, hasResult: true))
        #expect(!CommandPolicy(mode: .bypass).needsApproval(markedForReview: false, hasResult: true))
        #expect(CommandPolicy(mode: .bypass).needsApproval(markedForReview: true, hasResult: false))
    }

    @Test func pausesPastTheStepLimitUnlessExtended() {
        #expect(CommandPolicy.pause(step: 11, stepLimit: 10, extended: false, text: "a", last: nil, repeats: 0) == .checkpoint)
        #expect(CommandPolicy.pause(step: 10, stepLimit: 10, extended: false, text: "a", last: nil, repeats: 0) == nil)
        #expect(CommandPolicy.pause(step: 11, stepLimit: 10, extended: true, text: "a", last: nil, repeats: 0) == nil)
        #expect(CommandPolicy.pause(step: 999, stepLimit: 0, extended: false, text: "a", last: nil, repeats: 0) == nil)
    }

    @Test func pausesWhenTheSameCommandKeepsComingBack() {
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome(), repeats: 6) == .repeatPause)
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome(), repeats: 5) == nil)
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome("make", 2), repeats: 3) == .repeatPause)
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome("make", nil), repeats: 3) == .repeatPause)
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "other", last: outcome(), repeats: 9) == nil)
        #expect(CommandPolicy.pause(step: 11, stepLimit: 10, extended: false, text: "make", last: outcome(), repeats: 9) == .checkpoint)
    }

    @Test func fullAccessHasNoRepeatPause() {
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome(), repeats: 60,
                                    mode: .bypass) == nil)
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome("make", 2), repeats: 9,
                                    mode: .bypass) == nil)
        #expect(CommandPolicy.pause(step: 1, stepLimit: 0, extended: false, text: "make", last: outcome(), repeats: 6,
                                    mode: .run) == .repeatPause)
        // The step limit the user set still applies.
        #expect(CommandPolicy.pause(step: 11, stepLimit: 10, extended: false, text: "make", last: outcome(), repeats: 9,
                                    mode: .bypass) == .checkpoint)
        // Except in a run nobody watches: nobody could continue it.
        #expect(CommandPolicy.pause(step: 11, stepLimit: 10, extended: false, text: "make", last: outcome(), repeats: 9,
                                    mode: .bypass, unattended: true) == nil)
        #expect(CommandPolicy.pause(step: 11, stepLimit: 10, extended: false, text: "make", last: nil, repeats: 0,
                                    mode: .run, unattended: true) == .checkpoint)
    }

    @Test func theStricterModeAsksMore() {
        #expect(CommandMode.stricter(.bypass, .ask) == .ask && CommandMode.stricter(.run, .bypass) == .run)
        #expect(CommandMode.stricter(.bypass, .bypass) == .bypass)
    }

    @Test func countsRepeatsOfTheSameOutcome() {
        #expect(CommandPolicy.repeats(after: nil, outcome(), count: 4) == 1)
        #expect(CommandPolicy.repeats(after: outcome(), outcome(), count: 4) == 5)
        #expect(CommandPolicy.repeats(after: outcome("make", 0, "a"), outcome("make", 0, "b"), count: 4) == 1)
        #expect(CommandPolicy.repeats(after: outcome("make", 1, "a"), outcome("make", 1, "b"), count: 4) == 5)
        #expect(CommandPolicy.repeats(after: outcome("make", 1), outcome("make", 2), count: 4) == 1)
        #expect(CommandPolicy.repeats(after: outcome("a"), outcome("b"), count: 4) == 1)
    }
}

/// The policy against the rules CommandGate had before the extraction: every combination
/// of mode and flags, and generated checkpoint states.
@Suite struct CommandPolicyMatchesTheGate {
    @Test func admitShareAndApprovalMatchExhaustively() {
        for mode in modes {
            let policy = CommandPolicy(mode: mode)
            for marked in bools {
                for matches in bools {
                    let legacy = Legacy.update(mode: mode, manual: marked, untrusted: !matches)
                    let decision = policy.admit(CommandFacts(markedForReview: marked, matchesTurn: matches))
                    #expect((decision != .allow) == legacy.stopped && (decision == .review) == legacy.review, "\(mode) \(marked) \(matches)")
                }
                for result in bools {
                    #expect(policy.needsApproval(markedForReview: marked, hasResult: result)
                        == Legacy.needsApproval(mode: mode, manual: marked, reviewed: result))
                }
            }
            #expect((policy.share() == .allow) == Legacy.shares(mode: mode))
        }
    }

    @Test func checkpointMatchesOnGeneratedStates() {
        let commands = ["make", "make test", "ls"]
        Property.check { rng, seed, index in
            func generated() -> CommandOutcome? {
                rng.int(0...4) == 0 ? nil
                    : outcome(rng.pick(commands), rng.pick([nil, 0, 0, 1, 2]), rng.pick(["ok", "fail", ""]))
            }
            let previous = generated()
            let result = generated()
            let repeats = rng.int(0...8)
            let step = Int64(rng.int(1...15))
            let steps = rng.int(0...12)
            let extended = rng.int(0...1) == 0
            let text = rng.pick(commands)
            let legacy = Legacy.checkpoint(previous: previous, result: result, repeats: repeats, step: step, steps: steps,
                                           extended: extended, text: text)
            let count = result.map { CommandPolicy.repeats(after: previous, $0, count: repeats) } ?? repeats
            let pause = CommandPolicy.pause(step: step, stepLimit: steps, extended: extended, text: text, last: result, repeats: count)
            #expect(count == legacy.repeats && pause == legacy.pause, "seed \(seed) case \(index)")
        }
    }
}

/// A stricter mode never allows what a looser one does not, over generated facts.
@Suite struct CommandPolicyMonotonic {
    /// Pairs (stricter, looser) of modes, `allCases` being ordered strictest first.
    private static let pairs = modes.indices.flatMap { i in modes.indices.filter { $0 >= i }.map { (modes[i], modes[$0]) } }

    @Test func stricterModesAllowNoMore() {
        Property.check { rng, seed, index in
            let facts = CommandFacts(markedForReview: rng.int(0...1) == 0, matchesTurn: rng.int(0...1) == 0)
            let hasResult = rng.int(0...1) == 0
            let step = Int64(rng.int(1...20))
            let limit = rng.int(0...10)
            let extended = rng.int(0...1) == 0
            let last = rng.int(0...1) == 0 ? outcome("a", rng.pick([0, 1])) : nil
            let repeats = rng.int(0...8)
            func pause(_ mode: CommandMode) -> CommandPause? {
                CommandPolicy.pause(step: step, stepLimit: limit, extended: extended, text: "a", last: last, repeats: repeats,
                                    mode: mode)
            }
            for (strict, loose) in Self.pairs {
                let s = CommandPolicy(mode: strict)
                let l = CommandPolicy(mode: loose)
                let label = "seed \(seed) case \(index): \(strict) vs \(loose)"
                // Runs by itself: admitted and not paused.
                let runsStrict = s.admit(facts) == .allow && pause(strict) == nil
                let runsLoose = l.admit(facts) == .allow && pause(loose) == nil
                #expect(!runsStrict || runsLoose, "\(label)")
                #expect(s.share() != .allow || l.share() == .allow, "\(label)")
                #expect(!l.needsApproval(markedForReview: facts.markedForReview, hasResult: hasResult)
                    || s.needsApproval(markedForReview: facts.markedForReview, hasResult: hasResult), "\(label)")
            }
        }
    }

    @Test func nothingRunsOrIsSharedForACommandMarkedForReview() {
        for mode in modes {
            let policy = CommandPolicy(mode: mode)
            #expect(policy.admit(CommandFacts(markedForReview: true, matchesTurn: true)) != .allow)
            #expect(policy.needsApproval(markedForReview: true, hasResult: true))
        }
    }
}
