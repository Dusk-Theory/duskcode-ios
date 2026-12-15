import Foundation

/// One URLSession per call: ephemeral, no cache or cookies, the call's timeout for the
/// whole exchange (reqwest's `timeout`), https only, redirects not followed.
final class Transport: Sendable {
    let session: URLSession

    init(timeout: Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = TimeInterval(timeout)
        configuration.timeoutIntervalForResource = TimeInterval(timeout)
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    func close() {
        session.invalidateAndCancel()
    }

    /// reqwest with `https_only` fails to send anything else; that surfaces as a connection error.
    func url(_ text: String, allowsHTTP: Bool) throws -> URL {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), url.host != nil,
              scheme == "https" || allowsHTTP && scheme == "http" else {
            throw DuskError.connection
        }
        return url
    }

    /// Transport errors as the dusk codes `send` used; cancellation stays cancellation.
    static func map(_ error: any Error) -> any Error {
        if error is DuskError || error is CancellationError { return error }
        if Task.isCancelled { return CancellationError() }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return CancellationError()
            case .timedOut: return DuskError.serverTimeout
            default: return DuskError.connection
            }
        }
        return DuskError.connection
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
