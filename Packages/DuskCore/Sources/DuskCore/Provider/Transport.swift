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

    /// Only https leaves the device, and plain http to a local server (`dusk.cleartext`
    /// otherwise); an address that is not a URL is a connection error.
    func url(_ text: String, allowsHTTP: Bool) throws -> URL {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), url.host != nil,
              scheme == "https" || scheme == "http" else {
            throw DuskError.connection
        }
        guard scheme == "https" || allowsHTTP else { throw DuskError.cleartext }
        return url
    }

    /// Transport errors as dusk diagnostics that name the cause; cancellation stays
    /// cancellation.
    static func map(_ error: any Error) -> any Error {
        if error is DuskError || error is CancellationError { return error }
        if Task.isCancelled { return CancellationError() }
        guard let error = error as? URLError else { return DuskError.connection }
        return error.code == .cancelled ? CancellationError() : diagnostic(error.code)
    }

    /// The diagnostic of a URLError other than cancellation.
    static func diagnostic(_ code: URLError.Code) -> DuskError {
        switch code {
        case .timedOut: .serverTimeout
        case .cannotFindHost, .dnsLookupFailed: .hostNotFound
        case .cannotConnectToHost: .refused
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: .offline
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired: .tls
        case .appTransportSecurityRequiresSecureConnection: .cleartext
        default: .network(code.rawValue)
        }
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
