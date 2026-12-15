// open_url: the model asks to open a link for the user. Nothing opens by itself: the app
// shows the host and the whole address and the user opens it, shares it or says no.
import Foundation

/// What the user did with a link the model offered.
public enum OpenURLChoice: Sendable, Equatable {
    case opened
    case shared
    case declined
}

public struct OpenURLTool: ConnectorTool {
    /// Asks the user; returns what they chose. `reason` is the model's words, shown as such.
    let confirm: @Sendable (_ url: URL, _ reason: String?) async -> OpenURLChoice

    public init(confirm: @escaping @Sendable (_ url: URL, _ reason: String?) async -> OpenURLChoice) {
        self.confirm = confirm
    }

    public var name: String { "open_url" }

    public var description: String {
        "Offer the user a web link to open in their browser or share. The user sees the address and decides; "
            + "nothing opens without them. Give reason in a few words."
    }

    public var schema: String {
        """
        {"type":"object","properties":{\
        "url":{"type":"string","description":"An http or https URL."},\
        "reason":{"type":"string","maxLength":200,"description":"Why the user may want it."}},\
        "required":["url"],"additionalProperties":false}
        """
    }

    public func run(_ arguments: String) async throws -> String {
        let arguments = try ConnectorArguments(arguments, allowed: ["url", "reason"])
        let url = try Self.checked(arguments.url("url"))
        let reason = try arguments.string("reason", max: 200).map(DisplayImageTool.printable)
        switch await confirm(url, reason) {
        case .opened: return "The user opened the link."
        case .shared: return "The user shared the link."
        case .declined: throw ConnectorError.declined
        }
    }

    /// An http(s) URL without credentials, at most 4096 bytes.
    static func checked(_ url: URL) throws -> URL {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              url.absoluteString.utf8.count <= 4096 else { throw ConnectorError.arguments("url must be an http(s) URL without credentials") }
        return url
    }
}
