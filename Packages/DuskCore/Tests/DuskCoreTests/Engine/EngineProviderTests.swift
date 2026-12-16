// Saved provider profiles and the per-chat provider, model and effort.
import Foundation
import Testing
@testable import DuskCore

private func profile(_ name: String, _ endpoint: String, model: String = "m") -> ProviderProfile {
    ProviderProfile(name: name, endpoint: endpoint, model: model)
}

@Test func twoProfilesSwitchAndEachKeyStaysWithItsEndpoint() async throws {
    let f = try await Fixture()
    let first = try await f.engine.execute(.saveProvider(profile: profile("A", "https://a.test/v1/"), key: "key-a"))
    let a = try #require(first.settings.profiles.first)
    #expect(first.remote && first.hasKey && first.settings.endpoint == "https://a.test/v1" && first.settings.provider == a.id)
    #expect(first.settings.consented == ["a.test"])
    let second = try await f.engine.execute(.saveProvider(profile: profile("B", "https://b.test/v1", model: "n"), key: "key-b"))
    #expect(second.settings.profiles.count == 2 && second.settings.remoteModel == "n")
    _ = try await f.engine.models(endpoint: "https://a.test/v1", key: nil)
    _ = try await f.engine.models(endpoint: "https://b.test/v1", key: nil)
    #expect(f.provider.catalogs == [["https://a.test/v1", "key-a"], ["https://b.test/v1", "key-b"]])
    let back = try await f.engine.execute(.selectProvider(id: a.id))
    #expect(back.settings.endpoint == "https://a.test/v1" && back.settings.remoteModel == "m" && back.hasKey)
    // A profile without a key, or with an endpoint the key was not given for, is refused.
    #expect(await code { try await f.engine.execute(.saveProvider(profile: profile("C", "https://c.test/v1"), key: nil)) }
        == "dusk.key_required")
    #expect(await code { try await f.engine.execute(.unlock(endpoint: "https://elsewhere.test/v1", key: "x")) } == "dusk.stale")
    let forgotten = try await f.engine.execute(.forgetProvider(id: a.id))
    #expect(!forgotten.remote && forgotten.settings.endpoint.isEmpty && forgotten.settings.profiles.count == 1)
    _ = try await f.engine.models(endpoint: "https://a.test/v1", key: nil)
    #expect(f.provider.catalogs.last == ["https://a.test/v1", ""])
}

@Test func httpIsOnlyForLocalProfilesOnLocalHosts() async throws {
    let f = try await Fixture()
    var lan = profile("LAN", "http://192.168.1.20:11434/v1")
    lan.keyless = true
    lan.local = true
    lan.model = "llama"
    #expect(try await f.engine.execute(.saveProvider(profile: lan, key: nil)).remote)
    var outside = lan
    outside.id = ""
    outside.endpoint = "http://example.org/v1"
    #expect(await code { try await f.engine.execute(.saveProvider(profile: outside, key: nil)) } == "dusk.invalid_url")
    var unflagged = profile("Plain", "http://10.0.0.2/v1")
    unflagged.keyless = true
    #expect(await code { try await f.engine.execute(.saveProvider(profile: unflagged, key: nil)) } == "dusk.invalid_url")
    #expect(LocalNetwork.isLocal(host: "127.0.0.1") && LocalNetwork.isLocal(host: "[::1]") && LocalNetwork.isLocal(host: "mac.local"))
    #expect(LocalNetwork.isLocal(host: "fd00::1") && !LocalNetwork.isLocal(host: "8.8.8.8") && !LocalNetwork.isLocal(host: "172.32.0.1"))
}

@Test func aChatSendsWithItsOwnProviderModelAndEffort() async throws {
    let f = try await Fixture()
    _ = try await f.engine.execute(.saveProvider(profile: profile("A", "https://a.test/v1"), key: "key-a"))
    let state = try await f.engine.execute(.saveProvider(profile: profile("B", "https://b.test/v1", model: "b-model"), key: "key-b"))
    let a = try #require(state.settings.profiles.first { $0.name == "A" })
    f.provider.run { _, _ in "ok" }
    var policy = Policy(provider: a.id, model: "gpt-4o-mini", effort: "default")
    _ = try await f.engine.execute(.context(chat: state.active, policy: policy))
    _ = try await f.engine.execute(.send(text: "hi"))
    _ = try await f.idle()
    let sent = try #require(f.provider.requests.last)
    #expect(sent.settings.endpoint == "https://a.test/v1" && sent.key == "key-a" && sent.settings.remoteModel == "gpt-4o-mini")
    #expect(!sent.settings.sendEffort && sent.settings.autoLimit == 128_000)
    policy.effort = "extreme"
    #expect(await code { try await f.engine.execute(.context(chat: state.active, policy: policy)) } == "dusk.invalid_policy")
}

@Test func profilesSavedWithAPresetKindStillRead() throws {
    let stored = #"""
    {"profiles":[
      {"id":"a","name":"OpenAI","kind":"openai","endpoint":"https://api.openai.com/v1","model":"gpt"},
      {"id":"b","name":"Ollama","kind":"ollama","endpoint":"http://localhost:11434/v1","model":"llama","keyless":true,"local":true},
      {"id":"c","name":"Mine","kind":"someday","endpoint":"https://x.test/v1"}
    ],"provider":"a","endpoint":"https://api.openai.com/v1","remoteModel":"gpt"}
    """#
    let settings = try JSONDecoder().decode(Settings.self, from: Data(stored.utf8))
    #expect(settings.profiles.map(\.id) == ["a", "b", "c"] && settings.activeProfile?.name == "OpenAI")
    #expect(settings.profiles[1].keyless && settings.profiles[1].local && settings.profiles[2].model.isEmpty)
    let written = String(decoding: try JSONEncoder().encode(settings.profiles[0]), as: UTF8.self)
    #expect(!written.contains("kind") && written.contains("api.openai.com"))
}

@Test func aNewProfileIsBlank() {
    let blank = ProviderProfile.blank
    #expect(blank.name.isEmpty && blank.endpoint.isEmpty && blank.id.isEmpty && !blank.keyless && !blank.local)
}
