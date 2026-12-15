// Connecting a provider: settings, the API key and the context window (native/src/app.rs).
import Foundation
import Testing
@testable import DuskCore

@Test func modelChangeAndServerLimit() async throws {
    let f = try await Fixture()
    var settings = Settings(endpoint: "https://example.org/v1", remoteModel: "gpt-4o")
    let known = try await f.engine.execute(.configure(settings: settings, remote: true, key: nil))
    #expect(known.settings.autoLimit == 128_000)
    #expect(known.settings.limitSource == "family")
    let small = try await f.engine.execute(.catalogLimit(endpoint: settings.endpoint, model: settings.remoteModel, limit: 256))
    #expect(small.settings.autoLimit == 256)
    #expect(small.settings.limitSource == "catalog")
    #expect(try await f.engine.execute(.catalogLimit(endpoint: settings.endpoint, model: "other", limit: 9)).settings.autoLimit == 256)
    #expect(try await f.engine.execute(.catalogLimit(endpoint: settings.endpoint, model: "gpt-4o", limit: 0)).settings.autoLimit == 256)
    #expect(await code { try await f.engine.execute(.send(text: String(repeating: "large ", count: 500))) } == "dusk.context_full")
    #expect(try await f.refresh().messages.isEmpty)
    settings.remoteModel = "unknown"
    let changed = try await f.engine.execute(.configure(settings: settings, remote: true, key: nil))
    #expect(changed.settings.autoLimit == 0)
    #expect(changed.settings.limitSource == "")
}

@Test func keyIsNotSerializedOrReusedForADifferentServer() async throws {
    let f = try await Fixture()
    var settings = try f.store.settings()
    settings.remoteModel = "llm"
    for bad in ["http://example.org", "https://user:key@example.org", "https://example.org/?key=secret"] {
        settings.endpoint = bad
        #expect(await code { try await f.engine.execute(.configure(settings: settings, remote: true, key: "k")) } != nil)
    }
    #expect(try await f.refresh().remote == false)
    settings.endpoint = "https://example.org/v1"
    let state = try await f.engine.execute(.configure(settings: settings, remote: true, key: "private-test-key"))
    #expect(state.hasKey && state.remote)
    #expect(!String(decoding: try JSONEncoder().encode(state), as: UTF8.self).contains("private-test-key"))
    // The same server keeps the key in memory when none is given.
    #expect(try await f.engine.execute(.configure(settings: settings, remote: true, key: nil)).hasKey)
    _ = try await f.engine.models(endpoint: settings.endpoint, key: nil)
    _ = try await f.engine.models(endpoint: "https://elsewhere.test/v1", key: nil)
    _ = try await f.engine.models(endpoint: "https://elsewhere.test/v1", key: "typed")
    #expect(f.provider.catalogs == [[settings.endpoint, "private-test-key"], ["https://elsewhere.test/v1", ""],
                                    ["https://elsewhere.test/v1", "typed"]])
    settings.endpoint = "https://example.com/v1"
    #expect(try await f.engine.execute(.configure(settings: settings, remote: true, key: nil)).hasKey == false)
    // Disconnecting forgets the key as well.
    _ = try await f.engine.execute(.configure(settings: settings, remote: true, key: "again"))
    let offline = try await f.engine.execute(.configure(settings: settings, remote: false, key: "ignored"))
    #expect(!offline.hasKey && !offline.remote)
}

@Test func theServersWindowIsRememberedAndOutranksTheCatalog() async throws {
    let f = try await Fixture()
    let settings = try await f.connect { $0.remoteModel = "gpt-4o" }.settings
    #expect(settings.limitSource == "family")
    f.provider.run { _, handlers in
        await handlers.event(.window(8192))
        throw DuskError.window(8192)
    }
    _ = try await f.engine.execute(.send(text: "hello"))
    let failed = try await eventually {
        let state = try await f.refresh()
        return state.generating == nil ? state : nil
    }
    #expect(failed.error == "dusk.window:8192")
    #expect(failed.settings.autoLimit == 8192 && failed.settings.limitSource == "server")
    let catalog = try await f.engine.execute(.catalogLimit(endpoint: endpoint, model: "gpt-4o", limit: 128_000))
    #expect(catalog.settings.autoLimit == 8192)
    var typed = settings
    typed.autoLimit = 32_000
    #expect(try await f.engine.execute(.configure(settings: typed, remote: true, key: nil)).settings.autoLimit == 8192)
    // A manual window is kept for a model the server said nothing about.
    typed.remoteModel = "custom"
    #expect(try await f.engine.execute(.configure(settings: typed, remote: true, key: nil)).settings.autoLimit == 0)
    typed.autoLimit = 32_000
    typed.limitSource = ""
    let manual = try await f.engine.execute(.configure(settings: typed, remote: true, key: nil)).settings
    #expect(manual.autoLimit == 32_000 && manual.limitSource == "")

    // The window of a model the user has left meanwhile is not written to the new one.
    let gate = Gate()
    f.provider.run { _, handlers in
        try await gate.wait()
        await handlers.event(.window(1000))
        throw DuskError.window(1000)
    }
    _ = try await f.engine.execute(.send(text: "again"))
    typed.remoteModel = "another"
    _ = try await f.engine.execute(.configure(settings: typed, remote: true, key: nil))
    gate.open()
    #expect(try await f.idle().settings.limitSource == "")
}
