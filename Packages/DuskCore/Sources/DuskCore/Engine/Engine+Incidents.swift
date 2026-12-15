// What the engine tells `Dependencies.incidents`: requests that threw, turns that failed and
// records that failed their integrity check. Only names and diagnostics go out, never a
// request's payload (a message, a key); the sink masks keys a server may quote in an error.
import Foundation

extension Engine {
    /// A request that threw. A `dusk.` diagnostic is the user's to act on (a warning);
    /// anything else is a failure of the app (an error). Cancellation is not reported.
    func report(_ error: any Error, request: String) {
        guard let sink = dependencies.incidents, !(error is CancellationError) else { return }
        let level: LogLevel = error is DuskError ? .warning : .error
        sink.record(Incident(level, .engine, "\(request) failed: \(Self.text(of: error))"))
    }

    /// A turn that ended without an answer: `failure` is a `dusk.` code or what the
    /// provider said.
    func reportTurn(_ failure: String, model: String) {
        let level: LogLevel = failure == DuskError.interrupted.code ? .warning : .error
        dependencies.incidents?.record(Incident(level, .turn, "turn failed (\(model)): \(failure)"))
    }

    func reportTampering(_ tampering: Tampering) {
        let names = [(Tampering.settings, "settings"), (.policy, "policy"), (.project, "project"),
                     (.schedule, "schedule")]
            .filter { tampering.contains($0.0) }.map(\.1)
        dependencies.incidents?.record(Incident(.error, .store, "records reset after a failed integrity check: "
            + names.joined(separator: ", ")))
    }

    /// The case name of a request, without its values.
    static func name(of request: Request) -> String {
        Mirror(reflecting: request).children.first?.label ?? String(describing: request)
    }

    private static func text(of error: any Error) -> String {
        if let error = error as? DuskError { return error.code }
        if let error = error as? LocalizedError, let description = error.errorDescription { return description }
        return String(describing: error)
    }
}
