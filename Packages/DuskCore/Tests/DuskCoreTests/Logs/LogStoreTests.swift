// The log file: keys never reach it, it rotates at its cap, the switch silences it, links are
// not followed; the engine's incidents land in it; a planted run marker is found.
import Foundation
import Testing
@testable import DuskCore

private final class Folder {
    let url = FileManager.default.temporaryDirectory.appending(path: "dusk-logs-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: url) }

    func text(_ name: String) -> String {
        (try? String(contentsOf: url.appending(path: name), encoding: .utf8)) ?? ""
    }
}

private let pasted = "s\u{6b}-proj-Q1w2E3r4T5y6U7i8O9p0A1s2D3f4G5h6_J7k8-L9z"

@Test func aKeyInAMessageNeverReachesTheFile() async throws {
    let folder = Folder()
    let store = LogStore(directory: folder.url, mirror: false)
    store.log(.error, .turn, "Incorrect API key provided: \(pasted). Check OPENAI_API_KEY=\(pasted)")
    let entries = await store.entries()
    let written = folder.text(LogStore.fileName)
    #expect(entries.count == 1 && entries[0].category == .turn && entries[0].level == .error)
    #expect(!written.isEmpty && !written.contains("Q1w2E3r4T5y6U7i8O9p0"))
    #expect(!entries[0].message.contains("Q1w2E3r4T5y6U7i8O9p0"))
}

@Test func aKeyInAFailedTurnNeverReachesTheFile() async throws {
    let folder = Folder()
    let logs = LogStore(directory: folder.url, mirror: false)
    let f = try await Fixture(incidents: logs)
    try await f.connect()
    struct Refused: LocalizedError { var errorDescription: String? { "Incorrect API key provided: \(pasted)" } }
    f.provider.run { _, _ in throw Refused() }
    _ = try await f.engine.execute(.send(text: "my key is \(pasted)"))
    _ = try await f.idle()
    _ = await code { try await f.engine.execute(.send(text: "   ")) }
    let entries = await logs.entries()
    #expect(entries.contains { $0.category == .turn && $0.message.contains("Incorrect API key provided: sk-proj-Q1w") })
    #expect(entries.contains { $0.category == .engine && $0.message == "send failed: dusk.empty_message" })
    #expect(!folder.text(LogStore.fileName).contains("Q1w2E3r4T5y6U7i8O9p0"))
}

@Test func anUnreachableServerIsLoggedByItsHostOnly() async throws {
    let folder = Folder()
    let logs = LogStore(directory: folder.url, mirror: false)
    let f = try await Fixture(incidents: logs)
    try await f.connect { $0.endpoint = "https://Example.TEST/v1/private-path" }
    f.provider.run { _, _ in throw DuskError.hostNotFound }
    _ = try await f.engine.execute(.send(text: "hi"))
    _ = try await f.idle()
    let entries = await logs.entries()
    #expect(entries.contains {
        $0.category == .turn && $0.level == .warning && $0.message == "turn failed (test) at example.test: dusk.host_not_found"
    })
    #expect(!folder.text(LogStore.fileName).contains("private-path"))
}

@Test func theFileRotatesAtItsCap() async throws {
    let folder = Folder()
    let store = LogStore(directory: folder.url, maxBytes: 1_000, mirror: false)
    for index in 0..<40 { store.log(.info, .app, "line \(index) " + String(repeating: "x", count: 40)) }
    let entries = await store.entries()
    let size = { (name: String) in folder.text(name).utf8.count }
    #expect(size(LogStore.fileName) <= 1_000 && size(LogStore.olderName) <= 1_000)
    #expect(entries.last?.message.hasPrefix("line 39 ") == true)
    #expect(entries.count < 40)
    try await store.clear()
    #expect(await store.entries().isEmpty)
}

@Test func theSwitchSilencesTheLog() async throws {
    let folder = Folder()
    let store = LogStore(directory: folder.url, enabled: false, mirror: false)
    store.log(.fault, .crash, "dropped")
    #expect(await store.entries().isEmpty)
    store.setEnabled(true)
    store.log(.info, .app, "kept")
    #expect(await store.entries().map(\.message) == ["kept"])
}

@Test func aLinkPlantedAtTheLogIsNotFollowed() async throws {
    let folder = Folder()
    try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
    let target = folder.url.appending(path: "elsewhere")
    try Data("secret\n".utf8).write(to: target)
    try FileManager.default.createSymbolicLink(at: folder.url.appending(path: LogStore.fileName), withDestinationURL: target)
    let store = LogStore(directory: folder.url, mirror: false)
    store.log(.info, .app, "written")
    #expect(await store.entries().isEmpty)
    #expect(folder.text("elsewhere") == "secret\n")
}

@Test func filtersMatchLevelCategoryAndTextAndShareMasked() {
    let entries = [
        LogEntry(time: 0, level: .info, category: .app, message: "Запуск"),
        LogEntry(time: 1, level: .error, category: .turn, message: "Ошибка: \(pasted)"),
        LogEntry(time: 2, level: .warning, category: .engine, message: "send failed: dusk.busy"),
    ]
    #expect(entries.filter(LogFilter(minimum: .warning).matches).count == 2)
    #expect(entries.filter(LogFilter(category: .turn).matches).count == 1)
    #expect(entries.filter(LogFilter(query: "ОШИБКА").matches).count == 1)
    let text = LogFilter().text(entries)
    #expect(text.split(separator: "\n").count == 3 && !text.contains("Q1w2E3r4T5y6"))
    #expect(text.hasPrefix("1970-01-01T00:00:00.000Z INFO [app] Запуск"))
}

@Test func aPlantedRunMarkerIsFoundAtTheNextLaunch() throws {
    let folder = Folder()
    let marker = RunMarker(url: folder.url.appending(path: "running"))
    #expect(marker.unclean() == nil)
    marker.mark(Date(timeIntervalSince1970: 1_700_000_000))
    // The process ends here without `clear()`: the next launch finds the marker.
    #expect(RunMarker(url: marker.url).unclean() == Date(timeIntervalSince1970: 1_700_000_000))
    marker.clear()
    #expect(marker.unclean() == nil)
}
