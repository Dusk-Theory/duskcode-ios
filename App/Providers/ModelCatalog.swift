// Model lists by provider route for this launch, and the models picked lately. The lists are
// fetched once and shown at once afterwards; the recents are a harmless preference.
import DuskCore
import Foundation
import Observation

@MainActor @Observable
final class ModelCatalog {
    /// Models of each profile, as the server listed them.
    private var lists: [String: [ModelInfo]] = [:]
    private var sources: [String: ProviderProfile] = [:]
    /// A diagnostic code per profile whose list failed.
    private(set) var failures: [String: String] = [:]
    private(set) var loading: Set<String> = []
    /// "<profile id>/<model>", newest first.
    private(set) var recents: [String]

    @ObservationIgnored private let defaults: UserDefaults
    private static let recentsKey = "recent_models"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recents = (defaults.stringArray(forKey: Self.recentsKey) ?? []).filter { $0.count <= 300 }.prefix(8).map { $0 }
    }

    /// Fetch the list of `profile` unless it is here (or `refresh`).
    func load(_ profile: ProviderProfile, vm: ChatViewModel, refresh: Bool = false) async {
        let id = profile.id
        guard refresh || sources[id] != profile, !loading.contains(id) else { return }
        loading.insert(id)
        defer { loading.remove(id) }
        do {
            lists[id] = try await vm.models(endpoint: profile.endpoint, key: profile.keyless ? "" : nil, proxies: profile.proxies)
            sources[id] = profile
            failures[id] = nil
        } catch is CancellationError {
        } catch {
            failures[id] = (error as? DuskError)?.code ?? error.localizedDescription
        }
    }

    /// The listed models of `profile` without the hidden ones.
    func models(_ profile: ProviderProfile) -> [ModelInfo] {
        guard sources[profile.id] == profile else { return [] }
        return (lists[profile.id] ?? []).filter { !profile.hidden.contains($0.id) }
    }

    func remember(_ model: String, profile: String) {
        let entry = profile + "/" + model
        recents = Array(([entry] + recents.filter { $0 != entry }).prefix(8))
        defaults.set(recents, forKey: Self.recentsKey)
    }
}
