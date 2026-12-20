// Saved providers: any OpenAI-compatible server the user names. Profiles live in
// `Settings.profiles` (sealed with the settings); their keys live in the app's SecretStore.
import Foundation

/// One saved provider: where it is, which model it starts with and the models hidden from
/// the picker. The key is not part of it.
public struct ProviderProfile: Codable, Sendable, Equatable, Identifiable {
    /// Stable id, the Keychain name is `provider/<id>`. Empty asks the engine for a new one.
    public var id: String
    public var name: String
    /// Base URL: https, or http on a local network when `local`.
    public var endpoint: String
    /// The model new chats on this provider start with.
    public var model: String
    /// The server takes no key (most local servers).
    public var keyless: Bool
    /// Plain http to a loopback or private address is allowed (D4).
    public var local: Bool
    /// Model ids not shown in the picker.
    public var hidden: [String]
    public var proxies: [String] = []

    public var proxyText: String {
        get { proxies.joined(separator: "\n") }
        set { proxies = newValue.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    }

    public var validProxies: Bool { (try? ProviderProxy.validate(proxies)) != nil }

    public init(id: String = "", name: String, endpoint: String, model: String = "",
                keyless: Bool = false, local: Bool = false, hidden: [String] = []) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
        self.model = model
        self.keyless = keyless
        self.local = local
        self.hidden = hidden
    }

    /// A new profile: the user names the server and its address.
    public static var blank: ProviderProfile { ProviderProfile(name: "", endpoint: "") }

    /// Profiles saved before presets were dropped carry a `kind` ("openai", "ollama", …);
    /// it named the preset only, so it is not read, and is gone the next time they are saved.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        endpoint = try c.decode(String.self, forKey: .endpoint)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        keyless = try c.decodeIfPresent(Bool.self, forKey: .keyless) ?? false
        local = try c.decodeIfPresent(Bool.self, forKey: .local) ?? false
        proxies = try c.decodeIfPresent([String].self, forKey: .proxies) ?? []
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
    }

    /// The most profiles kept, and the most hidden models per profile.
    public static let limit = 32
    public static let hiddenLimit = 512

    /// The host data is sent to, lowercased; consent is asked per host (App Review 5.1.2).
    public var host: String? { URLComponents(string: endpoint)?.host?.lowercased() }

    /// `dusk.invalid_provider` for a blank or overlong name, a blank model or too many
    /// hidden ids; the endpoint rules of `Settings.checkEndpoint`.
    public func validate() throws {
        guard !name.isBlank, name.count <= 64, !model.isBlank, model.count <= 256, !id.isEmpty, id.count <= 64,
              hidden.count <= Self.hiddenLimit else { throw DuskError.invalidProvider }
        try ProviderProxy.validate(proxies)
        try Settings.checkEndpoint(endpoint, local: local)
    }
}
