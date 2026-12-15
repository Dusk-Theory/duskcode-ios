// Saved providers: the kinds with their presets and one saved profile. Profiles live in
// `Settings.profiles` (sealed with the settings); their keys live in the app's SecretStore.
import Foundation

/// What kind of server a profile talks to. Every kind speaks Chat Completions today.
public enum ProviderKind: String, Codable, Sendable, CaseIterable {
    case openai, openrouter, deepseek, groq, mistral, lmstudio, ollama, custom

    /// The name shown for the kind.
    public var name: String {
        switch self {
        case .openai: "OpenAI"
        case .openrouter: "OpenRouter"
        case .deepseek: "DeepSeek"
        case .groq: "Groq"
        case .mistral: "Mistral"
        case .lmstudio: "LM Studio"
        case .ollama: "Ollama"
        case .custom: "Custom"
        }
    }

    /// The endpoint the preset fills in. Local servers name this device; on a phone the
    /// user puts the address of the computer that runs the server.
    public var endpoint: String {
        switch self {
        case .openai: "https://api.openai.com/v1"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .deepseek: "https://api.deepseek.com/v1"
        case .groq: "https://api.groq.com/openai/v1"
        case .mistral: "https://api.mistral.ai/v1"
        case .lmstudio: "http://localhost:1234/v1"
        case .ollama: "http://localhost:11434/v1"
        case .custom: ""
        }
    }

    /// A server on the user's own network (D4): plain http is allowed, no key is needed.
    public var local: Bool { self == .lmstudio || self == .ollama }

    /// The request format (`RoutingProvider`).
    public var wire: String { RoutingProvider.openAIChat }
}

/// One saved provider: where it is, which model it starts with and the models hidden from
/// the picker. The key is not part of it.
public struct ProviderProfile: Codable, Sendable, Equatable, Identifiable {
    /// Stable id, the Keychain name is `provider/<id>`. Empty asks the engine for a new one.
    public var id: String
    public var name: String
    public var kind: ProviderKind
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

    public init(id: String = "", name: String, kind: ProviderKind, endpoint: String, model: String = "",
                keyless: Bool = false, local: Bool = false, hidden: [String] = []) {
        self.id = id
        self.name = name
        self.kind = kind
        self.endpoint = endpoint
        self.model = model
        self.keyless = keyless
        self.local = local
        self.hidden = hidden
    }

    /// A new profile filled from a preset.
    public static func preset(_ kind: ProviderKind) -> ProviderProfile {
        ProviderProfile(name: kind == .custom ? "" : kind.name, kind: kind, endpoint: kind.endpoint,
                        keyless: kind.local, local: kind.local)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try c.decodeIfPresent(ProviderKind.self, forKey: .kind) ?? .custom
        endpoint = try c.decode(String.self, forKey: .endpoint)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        keyless = try c.decodeIfPresent(Bool.self, forKey: .keyless) ?? false
        local = try c.decodeIfPresent(Bool.self, forKey: .local) ?? false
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
        try Settings.checkEndpoint(endpoint, local: local)
    }
}
