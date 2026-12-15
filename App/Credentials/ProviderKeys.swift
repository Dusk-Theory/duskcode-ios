// Keeps the provider keys of the Keychain and of the engine in step: restore at launch,
// save with a profile, forget with it. D5: keys are always stored.
import DuskCore
import Foundation

struct ProviderKeys: Sendable {
    let secrets: any SecretStore

    /// The name an earlier version of this app (before profiles) saved the key under.
    private static let single = SecretBinding.provider("default")

    /// After the database opened: hand the engine every saved profile's key, turn the
    /// provider of an earlier version into a profile, and reconnect the active profile.
    func restore(_ opened: Snapshot, engine: Engine) async throws -> Snapshot {
        var state = opened
        let settings = state.settings
        if settings.profiles.isEmpty, settings.rememberProvider, !settings.endpoint.isEmpty, !settings.remoteModel.isBlank {
            return try await adopt(settings, engine: engine) ?? state
        }
        for profile in settings.profiles where !profile.keyless {
            // A key bound to another endpoint, or none, leaves the profile without one.
            guard let key = try? secrets.secret(SecretBinding.provider(profile.id), endpoint: profile.endpoint) else { continue }
            state = try await engine.execute(.unlock(endpoint: profile.endpoint, key: key))
        }
        if let active = settings.activeProfile, !state.remote {
            state = try await engine.execute(.selectProvider(id: active.id))
        }
        return state
    }

    /// The single provider of an earlier version as a saved profile with its key.
    private func adopt(_ settings: Settings, engine: Engine) async throws -> Snapshot? {
        let endpoint = settings.endpoint
        guard let key = try secrets.secret(Self.single, endpoint: endpoint)
            ?? ProviderVault().adopt(endpoint: endpoint, into: secrets, name: Self.single) else { return nil }
        let profile = ProviderProfile(id: UUID().uuidString.lowercased(), name: URLComponents(string: endpoint)?.host ?? "Custom",
                                      kind: .custom, endpoint: endpoint, model: settings.remoteModel, keyless: key.isEmpty)
        let state = try await engine.execute(.saveProvider(profile: profile, key: key.isEmpty ? nil : key))
        if !key.isEmpty { try save(key, for: profile) }
        try secrets.delete(Self.single)
        return state
    }

    /// Store the key of a saved profile, bound to its endpoint.
    func save(_ key: String, for profile: ProviderProfile) throws {
        try secrets.save(key, name: SecretBinding.provider(profile.id), endpoint: profile.endpoint)
    }

    func forget(_ id: String) throws {
        try secrets.delete(SecretBinding.provider(id))
    }

    /// Names of the stored secrets, for the Secrets page. Values are never read here.
    func names() -> [String] {
        (try? secrets.names()) ?? []
    }

    func forgetAll() throws {
        try secrets.deleteAll()
    }
}
