// A loopback HTTP server that replays scripted replies to the provider under test.
import Foundation
import Network

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func with<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    var get: Value { with { $0 } }
}

struct FixtureRequest: @unchecked Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:] }
    var messages: [[String: Any]] { json["messages"] as? [[String: Any]] ?? [] }
}

struct FixtureReply: Sendable {
    var status = 200
    var mime = "application/json"
    /// Written one after another, `pause` apart.
    var chunks: [String]
    var pause: TimeInterval = 0
    /// Wait before the head of the reply.
    var delay: TimeInterval = 0
    var headers: [String: String] = [:]
    /// A binary body sent instead of `chunks`.
    var bytes: Data?

    static func json(_ value: Any, status: Int = 200) -> FixtureReply {
        let data = try! JSONSerialization.data(withJSONObject: value)
        return FixtureReply(status: status, chunks: [String(decoding: data, as: UTF8.self)])
    }

    static func sse(_ events: [Any], done: Bool = true) -> FixtureReply {
        var lines = events.map { event -> String in
            let data = try! JSONSerialization.data(withJSONObject: event)
            return "data: \(String(decoding: data, as: UTF8.self))\n\n"
        }
        if done { lines.append("data: [DONE]\n\n") }
        return FixtureReply(mime: "text/event-stream", chunks: lines)
    }
}

/// A one-request-per-connection HTTP/1.1 server on 127.0.0.1, answering in arrival order.
final class FixtureServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "fixture.server")
    private let handler: @Sendable (_ round: Int, _ request: FixtureRequest) -> FixtureReply
    private var round = 0
    let requests = Locked<[FixtureRequest]>([])
    private(set) var port: UInt16 = 0

    var endpoint: String { "http://127.0.0.1:\(port)/v1/" }

    init(_ handler: @escaping @Sendable (_ round: Int, _ request: FixtureRequest) -> FixtureReply) async throws {
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let resumed = Locked(false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready, .failed, .cancelled:
                    if resumed.with({ let was = $0; $0 = true; return !was }) { done.resume() }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        port = listener.port?.rawValue ?? 0
    }

    deinit { listener.cancel() }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, _ data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] chunk, _, complete, error in
            var data = data
            if let chunk { data.append(chunk) }
            if let request = Self.parse(data) {
                respond(connection, request)
            } else if complete || error != nil {
                connection.cancel()
            } else {
                receive(connection, data)
            }
        }
    }

    private static func parse(_ data: Data) -> FixtureRequest? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = head.first?.split(separator: " ") ?? []
        var headers: [String: String] = [:]
        for line in head.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        return FixtureRequest(method: start.first.map(String.init) ?? "", path: start.count > 1 ? String(start[1]) : "",
                              headers: headers, body: Data(body.prefix(length)))
    }

    private func respond(_ connection: NWConnection, _ request: FixtureRequest) {
        let round = self.round
        self.round += 1
        requests.with { $0.append(request) }
        let reply = handler(round, request)
        let body = reply.bytes.map { [$0] } ?? reply.chunks.map { Data($0.utf8) }
        var head = "HTTP/1.1 \(reply.status) Fixture\r\nContent-Type: \(reply.mime)\r\n"
        head += "Content-Length: \(body.reduce(0) { $0 + $1.count })\r\nConnection: close\r\n"
        for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        let parts = [Data(head.utf8)] + body
        queue.asyncAfter(deadline: .now() + reply.delay) {
            self.write(connection, parts[...], pause: reply.pause)
        }
    }

    private func write(_ connection: NWConnection, _ parts: ArraySlice<Data>, pause: TimeInterval) {
        guard let first = parts.first else {
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }
        connection.send(content: first, completion: .contentProcessed { [self] error in
            guard error == nil else { return connection.cancel() }
            queue.asyncAfter(deadline: .now() + (parts.count > 1 ? pause : 0)) {
                self.write(connection, parts.dropFirst(), pause: pause)
            }
        })
    }
}
