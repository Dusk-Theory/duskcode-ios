// A small MCP client over Streamable HTTP (protocol 2025-03-26 and later): `initialize`,
// `notifications/initialized`, `tools/list` with paging and `tools/call`, each a POST
// through the pinned-address `WebClient`, so the SSRF rules of the web tools hold. Answers
// come as JSON or as server-sent events; the session id the server gives is sent back, and
// a session the server forgot (404) is started again once.
//
// Not here yet: the GET stream for server-initiated messages, resumption, server requests
// (sampling, elicitation) and OAuth. A 401 is reported as `MCPError.unauthorized`.
import Foundation

/// One tool as the server lists it, before it is checked for the registry.
struct MCPListedTool: @unchecked Sendable {
    var name: String
    var description: String
    /// The raw `inputSchema` object.
    var schema: Any?
}

actor MCPClient {
    /// What a server answered to `initialize`, kept while the server keeps the session.
    private struct Session {
        var id: String?
        var version: String
    }

    /// The most tools listed per server, and the most pages asked for them.
    static let maxTools = 64
    static let maxPages = 8
    /// Characters of a tool call's text kept for the model.
    static let maxResult = 64 * 1024

    private let web: WebClient
    private var sessions: [String: Session] = [:]
    private var serial = 0

    init(web: WebClient = WebClient()) {
        self.web = web
    }

    /// The policy of every request to `server`: JSON or event streams up to 1 MiB, no
    /// redirects, https on any port the user typed to public addresses, or for a local
    /// server the user's own network as for providers (D4).
    static func policy(_ server: MCPServer, timeout: Duration) -> WebPolicy {
        var base = WebPolicy(maxRedirects: 0, maxBody: 1 << 20, timeout: timeout,
                             contentTypes: ["application/json", "text/event-stream"])
        base.port = nil
        return server.local ? .userEndpoint(base) : base
    }

    /// Forget the session of a server that was changed or removed.
    func forget(_ id: String) {
        sessions = sessions.filter { !$0.key.hasPrefix(id + " ") }
    }

    /// Every tool the server lists, at most `maxTools`; `more` when it had more.
    func tools(_ server: MCPServer, secret: String?) async throws -> (tools: [MCPListedTool], more: Bool) {
        var tools: [MCPListedTool] = []
        var cursor: String?
        for _ in 0..<Self.maxPages {
            let params: [String: Any] = cursor.map { ["cursor": $0] } ?? [:]
            let result = try await call(server, secret: secret, method: "tools/list", params: params, timeout: .seconds(30))
            guard let listed = result["tools"] as? [Any] else { throw MCPError.malformed }
            for entry in listed {
                guard let tool = entry as? [String: Any], let name = tool["name"] as? String, !name.isEmpty,
                      name.utf8.count <= 128 else { continue }
                if tools.count == Self.maxTools { return (tools, true) }
                let description = (tool["description"] as? String) ?? (tool["title"] as? String) ?? ""
                tools.append(MCPListedTool(name: name, description: description, schema: tool["inputSchema"]))
            }
            guard let next = result["nextCursor"] as? String, !next.isEmpty, next.utf8.count <= 1024 else { return (tools, false) }
            cursor = next
        }
        return (tools, true)
    }

    /// Call tool `name` with `arguments` (a JSON object as text); the text for the model.
    func run(_ server: MCPServer, secret: String?, tool name: String, arguments: String) async throws -> String {
        let object = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
        let result = try await call(server, secret: secret, method: "tools/call",
                                    params: ["name": name, "arguments": object], timeout: .seconds(120))
        return Self.text(result)
    }

    /// One request in the server's session, starting the session first when there is none.
    private func call(_ server: MCPServer, secret: String?, method: String, params: [String: Any],
                      timeout: Duration) async throws -> [String: Any] {
        let key = server.id + " " + server.url
        var session: Session
        if let known = sessions[key] {
            session = known
        } else {
            session = try await start(server, secret: secret)
        }
        do {
            return try await post(server, secret: secret, session: session, method: method, params: params, timeout: timeout)
        } catch MCPError.web(.status(404)) where session.id != nil {
            // The server ended the session: start a new one and ask once more.
            sessions[key] = nil
            session = try await start(server, secret: secret)
            return try await post(server, secret: secret, session: session, method: method, params: params, timeout: timeout)
        }
    }

    /// `initialize`, a version both sides speak, then `notifications/initialized`.
    private func start(_ server: MCPServer, secret: String?) async throws -> Session {
        let id = nextID()
        let body = try MCPWire.initialize(id: id)
        let response = try await send(server, secret: secret, session: nil, body: body, id: id, timeout: .seconds(30))
        guard let result = try MCPWire.result(id: id, body: response.body, mediaType: response.mediaType) else {
            throw MCPError.malformed
        }
        guard let version = result["protocolVersion"] as? String else { throw MCPError.malformed }
        guard MCPWire.versions.contains(version) else { throw MCPError.version(version) }
        let sessionID = response.headers["mcp-session-id"].flatMap(Self.cleanSessionID)
        let session = Session(id: sessionID, version: version)
        _ = try await send(server, secret: secret, session: session, body: try MCPWire.notification("notifications/initialized"),
                           id: nil, timeout: .seconds(30))
        sessions[server.id + " " + server.url] = session
        return session
    }

    private func post(_ server: MCPServer, secret: String?, session: Session, method: String, params: [String: Any],
                      timeout: Duration) async throws -> [String: Any] {
        let id = nextID()
        let body = try MCPWire.request(id: id, method: method, params: params)
        let response = try await send(server, secret: secret, session: session, body: body, id: id, timeout: timeout)
        guard let result = try MCPWire.result(id: id, body: response.body, mediaType: response.mediaType) else {
            throw MCPError.malformed
        }
        return result
    }

    /// One POST. `id` nil sends a notification, whose answer is a bare 202.
    private func send(_ server: MCPServer, secret: String?, session: Session?, body: Data, id: Int?,
                      timeout: Duration) async throws -> WebResponse {
        guard let url = URL(string: server.url) else { throw MCPError.web(.invalidURL) }
        var headers = ["Content-Type": "application/json", "Accept": MCPWire.accept]
        if let session {
            headers["MCP-Protocol-Version"] = session.version
            if let id = session.id { headers["Mcp-Session-Id"] = id }
        }
        if !server.header.isEmpty, let secret { headers[server.header] = server.headerValue(secret) }
        var until: (@Sendable (Data) -> Bool)?
        if let id { until = { @Sendable body in MCPWire.holds(id: id, body) } }
        do {
            return try await web.post(url, body: body, policy: Self.policy(server, timeout: timeout), headers: headers, until: until)
        } catch let error as WebError {
            if case let .status(code) = error, code == 401 || code == 403 { throw MCPError.unauthorized }
            throw MCPError.web(error)
        }
    }

    private func nextID() -> Int {
        serial += 1
        return serial
    }

    /// A session id is visible ASCII (the spec's rule); anything else is not sent back.
    private static func cleanSessionID(_ text: String) -> String? {
        guard !text.isEmpty, text.utf8.count <= 256, text.utf8.allSatisfy({ $0 >= 0x21 && $0 <= 0x7E }) else { return nil }
        return text
    }

    /// The text of a `tools/call` result: its text parts in order, other parts named, the
    /// structured content when there is no text, capped at `maxResult` characters.
    static func text(_ result: [String: Any]) -> String {
        var parts: [String] = []
        for item in result["content"] as? [Any] ?? [] {
            guard let item = item as? [String: Any] else { continue }
            switch item["type"] as? String {
            case "text": if let text = item["text"] as? String { parts.append(text) }
            case "image": parts.append("[an image the app does not show to the model]")
            case "audio": parts.append("[audio the app does not pass on]")
            case "resource":
                let resource = item["resource"] as? [String: Any]
                if let text = resource?["text"] as? String {
                    parts.append(text)
                } else {
                    parts.append("[a resource: \((resource?["uri"] as? String)?.prefix(300) ?? "")]")
                }
            case "resource_link": parts.append("[a link: \((item["uri"] as? String)?.prefix(300) ?? "")]")
            default: continue
            }
        }
        if parts.isEmpty, let structured = result["structuredContent"],
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.sortedKeys]) {
            parts.append(String(decoding: data, as: UTF8.self))
        }
        var text = parts.joined(separator: "\n\n")
        if text.count > maxResult {
            text = String(text.prefix(maxResult)) + "\n[… cut: the result was longer than \(maxResult) characters]"
        }
        if text.isEmpty { text = "(The tool returned no text.)" }
        return (result["isError"] as? Bool) == true ? "The tool reported an error:\n" + text : text
    }
}
