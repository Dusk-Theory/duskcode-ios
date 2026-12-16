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
    /// provider said. A server that could not be reached is named by its host.
    func reportTurn(_ failure: String, model: String, endpoint: String) {
        let unreachable = DuskError(failure).isNetwork
        let level: LogLevel = failure == DuskError.interrupted.code || unreachable ? .warning : .error
        let place = unreachable ? Self.host(endpoint).map { " at \($0)" } ?? "" : ""
        dependencies.incidents?.record(Incident(level, .turn, "turn failed (\(model))\(place): \(failure)"))
    }

    /// A provider request that could not reach its server: the diagnostic and the host,
    /// never the path, the query or the key. Other failures are the caller's to show.
    func reportUnreachable(_ error: any Error, endpoint: String, request: String) {
        guard let error = error as? DuskError, error.isNetwork else { return }
        let place = Self.host(endpoint).map { " at \($0)" } ?? ""
        dependencies.incidents?.record(Incident(.warning, .engine, "\(request) failed\(place): \(error.code)"))
    }

    /// The lowercased host of an endpoint, nil when it has none.
    static func host(_ endpoint: String) -> String? {
        URLComponents(string: endpoint)?.host?.lowercased()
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
