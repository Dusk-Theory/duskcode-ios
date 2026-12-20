import Foundation
import Network

/// One URLSession per call: ephemeral, no cache or cookies, the call's timeout for the
/// whole exchange (reqwest's `timeout`), https only, redirects not followed.
final class Transport: Sendable {
    let session: URLSession

    init(timeout: Int, proxies: [String] = []) throws {
        let configuration = URLSessionConfiguration.ephemeral
        try ProviderProxy.validate(proxies)
        if let route = proxies.randomElement() {
            configuration.proxyConfigurations = [try ProviderProxy.parse(route)]
        }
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

/// One route per provider exchange, including every tool round. No replay of POSTs.
enum ProviderProxy {
    static func parse(_ raw: String) throws -> ProxyConfiguration {
        guard raw.utf8.count <= 512,
              !raw.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URLComponents(string: raw), let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty, !host.contains("%"),
              !host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }),
              !host.contains("/"), !host.contains("@"), !host.contains("\\"),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let number = url.port, let port = UInt16(exactly: number), port > 0 else {
            throw DuskError.invalidProvider
        }
        let address = host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host
        let endpoint = NWEndpoint.hostPort(host: .init(address), port: .init(rawValue: port)!)
        var proxy: ProxyConfiguration
        switch scheme {
        case "http", "httpx": proxy = .init(httpCONNECTProxy: endpoint)
        case "https": proxy = .init(httpCONNECTProxy: endpoint, tlsOptions: NWProtocolTLS.Options())
        case "socks5", "socks5h": proxy = .init(socksv5Proxy: endpoint)
        default: throw DuskError.invalidProvider
        }
        proxy.allowFailover = false
        return proxy
    }

    static func validate(_ pool: [String]) throws {
        guard pool.count <= 32 else { throw DuskError.invalidProvider }
        for item in pool { _ = try parse(item) }
    }
}

extension Settings {
    func proxyPool(for address: String) -> [String] {
        if let activeProfile, activeProfile.endpoint == address { return activeProfile.proxies }
        return profiles.first { $0.endpoint == address }?.proxies ?? []
    }
}
