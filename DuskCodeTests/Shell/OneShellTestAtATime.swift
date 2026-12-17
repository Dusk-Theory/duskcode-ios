// Tests of the built-in shell take turns. Each line has its own environment and folder, but the
// working directory under them is the process' (Packages/IOSSystem/NATIVE.md, Lines side by
// side): a test's relative paths could meet the folder of another test's line started at the
// same moment. Lines side by side are tested on purpose, inside one test (`LineIsolationTests`).
import Testing

struct OneShellTestAtATime: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        await Turns.shared.take()
        do {
            try await function()
        } catch {
            await Turns.shared.give()
            throw error
        }
        await Turns.shared.give()
    }
}

extension Trait where Self == OneShellTestAtATime {
    /// Runs each test of the suite while no other test of the shell runs.
    static var oneShellTestAtATime: Self { Self() }
}

private actor Turns {
    static let shared = Turns()
    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
        guard taken else {
            taken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func give() {
        if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
    }
}
