// JSON helpers and a sample tool step shared by the wire-format tests.
import Foundation
import Testing
@testable import DuskCore

func json(_ value: some Encodable) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

func roundTrip<T: Codable & Equatable>(_ value: T) throws {
    let data = try JSONEncoder().encode(value)
    #expect(try JSONDecoder().decode(T.self, from: data) == value)
}

let sampleStep = ActivityStep(command: "ls", termux: false, path: "demo", output: "exit 0\n", stopped: false,
    report: Report(elapsed: 12, code: 0, changes: Changes(files: [
        FileDiff(path: "a.txt", kind: "modified", added: 1, removed: 1, patch: "-b\n+c\n", truncated: false),
    ], partial: false)))
