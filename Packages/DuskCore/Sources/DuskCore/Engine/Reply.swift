import Foundation
import os

/// The place one command result arrives at.
/// The provider's task waits here; the engine fulfils it from `submit` or cancels it.
/// Either side may come first, and cancelling the waiting task ends the wait by itself.
final class Reply: Sendable {
    private enum State: Sendable {
        case empty
        case waiting(CheckedContinuation<String, any Error>)
        case settled(Result<String, any Error>)
        case taken
    }

    private let state = OSAllocatedUnfairLock(initialState: State.empty)

    /// The result. Throws `CancellationError` when the turn was stopped.
    func wait() async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let settled: Result<String, any Error>? = state.withLock { state in
                    switch state {
                    case .empty:
                        state = .waiting(continuation)
                        return nil
                    case let .settled(result):
                        state = .taken
                        return result
                    case .waiting, .taken:
                        return .failure(DuskError.stale)
                    }
                }
                if let settled { continuation.resume(with: settled) }
            }
        } onCancel: {
            cancel()
        }
    }

    /// Hand over the output. False when nobody can receive it any more.
    func fulfil(_ output: String) -> Bool {
        settle(.success(output))
    }

    func cancel() {
        _ = settle(.failure(CancellationError()))
    }

    private func settle(_ result: Result<String, any Error>) -> Bool {
        let (waiter, accepted): (CheckedContinuation<String, any Error>?, Bool) = state.withLock { state in
            switch state {
            case .empty:
                state = .settled(result)
                return (nil, true)
            case let .waiting(continuation):
                state = .taken
                return (continuation, true)
            case .settled, .taken:
                return (nil, false)
            }
        }
        waiter?.resume(with: result)
        return accepted
    }
}
