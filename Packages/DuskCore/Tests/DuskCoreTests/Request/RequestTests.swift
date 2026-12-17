import Foundation
import Testing
@testable import DuskCore

@Test func requestUsesTheAndroidWireShape() throws {
    let send = try json(Request.send(text: "hi"))
    #expect(send["op"] as? String == "send")
    #expect(send["text"] as? String == "hi")
    #expect(send.count == 2)

    let result = try json(Request.toolResult(ToolResult(id: 7, output: "ok", report: Report(elapsed: 5, code: 0), incremental: true)))
    #expect(result["op"] as? String == "toolResult")
    #expect(result["id"] as? Int == 7)
    #expect(result["incremental"] as? Bool == true)
    #expect((result["report"] as? [String: Any])?["elapsed"] as? Int == 5)

    #expect(try json(Request.new).keys.sorted() == ["op"])
    let configure = try json(Request.configure(settings: .default, remote: false, key: nil))
    #expect(configure["key"] == nil)
    #expect((configure["settings"] as? [String: Any])?["remoteModel"] as? String == "")
}

@Test func everyRequestRoundTrips() throws {
    let all: [Request] = [
        .saveProject(chat: 1, project: Project(id: 0, name: "P", path: "p/q", note: "")),
        .attach(chat: 1, project: 3), .attach(chat: 1, project: nil), .forgetProject(id: 3),
        .context(chat: 1, policy: Policy(turns: -1, threshold: 0, note: "x")),
        .summarize(chat: 1, endpoint: "https://e/v1", model: "m"), .estimate(chat: 1, text: "t"),
        .diff(before: ["a": "1"], after: ["a": "2", "b": ""], partial: true),
        .open(path: "/tmp/dusk.db", plugins: ""), .poll, .refresh, .markdown(text: "# t"),
        .pin(chat: 1, id: 2, pinned: true), .fork(chat: 1, id: 2, title: "copy"), .count(text: "t"),
        .new, .select(id: 4), .rename(text: "name"), .delete,
        .configure(settings: Settings(effort: "high", zoom: 120), remote: true, key: "k"),
        .send(text: "hello"), .catalogLimit(endpoint: "https://e/v1", model: "m", limit: 8192),
        .zoom(percent: 90), .models(endpoint: "https://e/v1", key: nil),
        .toolResult(ToolResult(id: 9, output: "out", report: sampleStep.report)), .stop,
        .start(project: 3, temporary: true), .start(project: nil, temporary: false),
        .createProject(project: Project(id: 0, name: "N", path: "n", note: "")),
        .renameChat(id: -2, text: "t"), .deleteChat(id: 5), .pinChat(id: 5, pinned: true),
        .sendNow(text: "now", attachments: []),
    ]
    #expect(Set(all.map(\.op)).count == 31)
    for request in all { try roundTrip(request) }
}

@Test func requestDecodesAndroidJSON() throws {
    let text = #"{"op":"toolResult","id":3,"output":"done"}"#
    let request = try JSONDecoder().decode(Request.self, from: Data(text.utf8))
    #expect(request == .toolResult(ToolResult(id: 3, output: "done", report: nil, incremental: false)))
    let attach = try JSONDecoder().decode(Request.self, from: Data(#"{"op":"attach","chat":1,"project":null}"#.utf8))
    #expect(attach == .attach(chat: 1, project: nil))
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(Request.self, from: Data(#"{"op":"nope"}"#.utf8))
    }
}
