// Saved provider profiles: save, select, forget, and keys handed over at launch.
import Foundation

extension Engine {
    func saveProvider(_ input: ProviderProfile, key: String?, _ store: any ChatStore) throws {
        var profile = input
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.endpoint = OpenAIProvider.trimSlashes(profile.endpoint.trimmingCharacters(in: .whitespacesAndNewlines))
        if profile.id.isEmpty { profile.id = UUID().uuidString.lowercased() }
        try profile.validate()
        var settings = try store.settings()
        let typed = key.flatMap { $0.isEmpty ? nil : $0 }
        guard profile.keyless || typed != nil || !(keys[profile.endpoint] ?? "").isEmpty else { throw DuskError.keyRequired }
        if let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) {
            let old = settings.profiles[index]
            settings.profiles[index] = profile
            if old.endpoint != profile.endpoint { dropKey(old.endpoint, unlessUsedBy: settings.profiles) }
        } else {
            guard settings.profiles.count < ProviderProfile.limit else { throw DuskError.invalidProvider }
            settings.profiles.append(profile)
        }
        if let host = profile.host, !settings.consented.contains(host) { settings.consented.append(host) }
        try connect(profile, &settings, store)
        if let typed { keys[profile.endpoint] = typed }
    }

    func selectProvider(_ id: String, _ store: any ChatStore) throws {
        var settings = try store.settings()
        guard let profile = settings.profiles.first(where: { $0.id == id }) else { throw DuskError.stale }
        guard profile.keyless || !(keys[profile.endpoint] ?? "").isEmpty else { throw DuskError.keyRequired }
        try connect(profile, &settings, store)
    }

    func forgetProvider(_ id: String, _ store: any ChatStore) throws {
        var settings = try store.settings()
        guard let index = settings.profiles.firstIndex(where: { $0.id == id }) else { return }
        let profile = settings.profiles.remove(at: index)
        dropKey(profile.endpoint, unlessUsedBy: settings.profiles)
        if settings.provider == id {
            settings.provider = ""
            settings.endpoint = ""
            settings.remoteModel = ""
            settings.autoLimit = 0
            settings.limitSource = ""
            remote = false
        }
        try store.configure(settings)
    }

    /// A key for the endpoint of a saved profile, or an empty one to forget it; any other
    /// endpoint is `dusk.stale`.
    func unlock(endpoint: String, key: String, _ store: any ChatStore) throws {
        guard try store.settings().profiles.contains(where: { $0.endpoint == endpoint }) else { throw DuskError.stale }
        keys[endpoint] = key.isEmpty ? nil : key
    }

    /// Make `profile` the active one: the settings mirror its endpoint and model.
    private func connect(_ profile: ProviderProfile, _ settings: inout Settings, _ store: any ChatStore) throws {
        let changed = settings.endpoint != profile.endpoint || settings.remoteModel != profile.model
        settings.provider = profile.id
        settings.endpoint = profile.endpoint
        settings.remoteModel = profile.model
        if changed {
            settings.autoLimit = dependencies.planner.knownWindow(model: profile.model) ?? 0
            settings.limitSource = settings.autoLimit > 0 ? "family" : ""
        }
        try settings.validate(remote: true)
        try store.configure(settings)
        remote = true
    }

    private func dropKey(_ endpoint: String, unlessUsedBy profiles: [ProviderProfile]) {
        if !profiles.contains(where: { $0.endpoint == endpoint }) { keys[endpoint] = nil }
    }
}
