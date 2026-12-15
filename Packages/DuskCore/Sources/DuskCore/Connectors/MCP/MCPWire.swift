// JSON-RPC 2.0 as MCP's Streamable HTTP transport carries it: the messages the client
// sends, and the one answer it waits for in a JSON body or a server-sent event stream.
// Everything that arrives is untrusted: parsed with caps, anything unexpected refused.
import Foundation

/// Why an MCP server could not be used. `description` is plain English for the model; the
/// settings page shows its own words by case.
public enum MCPError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The request failed on the way (address refused, TLS, timeout, HTTP status).
    case web(WebError)
    /// The server wants a key or sign-in (HTTP 401 or 403). OAuth is not supported yet.
    case unauthorized
    /// The server speaks none of the protocol versions this client knows.
    case version(String)
    /// The server answered the call with a JSON-RPC error.
    case server(code: Int, message: String)
    /// The answer is not the JSON-RPC message expected, or misses it.
    case malformed
    /// The key could not be read from the Keychain, or is bound to another address.
    case key

    public var description: String {
        switch self {
        case let .web(error): "The MCP server could not be reached: \(error.message)"
        case .unauthorized: "The MCP server refused the request: it needs a valid key or a sign-in this app does not support yet."
        case let .version(version): "The MCP server speaks protocol version \(version.prefix(32)), which this app does not support."
        case let .server(code, message): "The MCP server answered with error \(code): \(message)"
        case .malformed: "The MCP server's answer could not be read."
        case .key: "The key for this MCP server could not be read; save it again in Settings › Connectors."
        }
    }
}

enum MCPWire {
    /// Protocol versions this client speaks, newest first; the first is asked for.
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    static let accept = "application/json, text/event-stream"
    /// Characters of a server's error message kept.
    static let maxMessage = 300

    /// A request with `id`; `params` must be JSON-serializable.
    static func request(id: Int, method: String, params: [String: Any]) throws -> Data {
        try encode(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
    }

    static func notification(_ method: String) throws -> Data {
        try encode(["jsonrpc": "2.0", "method": method])
    }

    static func initialize(id: Int) throws -> Data {
        try request(id: id, method: "initialize", params: [
            "protocolVersion": versions[0],
            "capabilities": [String: Any](),
            "clientInfo": ["name": "Duskcode", "version": "1.0"],
        ])
    }

    private static func encode(_ object: [String: Any]) throws -> Data {
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        } catch {
            throw MCPError.malformed
        }
    }

    /// The `result` of the answer to `id` in `body`: a JSON object (or a batch holding it) for
    /// `application/json`, else server-sent events. nil while a stream does not hold it yet.
    /// Throws `MCPError.server` for an error answer and `malformed` for a JSON body without it.
    static func result(id: Int, body: Data, mediaType: String) throws -> [String: Any]? {
        if mediaType == "text/event-stream" {
            for message in events(body) {
                if let result = try answer(id: id, in: message) { return result }
            }
            return nil
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: body) else { throw MCPError.malformed }
        let messages = (parsed as? [Any]) ?? [parsed]
        for message in messages {
            if let result = try answer(id: id, in: message) { return result }
        }
        throw MCPError.malformed
    }

    /// Whether a stream body already holds the answer to `id` (or an error for it).
    static func holds(id: Int, _ body: Data) -> Bool {
        events(body).contains { message in
            guard let object = message as? [String: Any] else { return false }
            return matches(object["id"], id) && (object["result"] != nil || object["error"] != nil)
        }
    }

    /// The `result` of `message` when it answers `id`.
    private static func answer(id: Int, in message: Any) throws -> [String: Any]? {
        guard let object = message as? [String: Any], matches(object["id"], id) else { return nil }
        if let error = object["error"] as? [String: Any] {
            let code = (error["code"] as? NSNumber)?.intValue ?? 0
            let text = (error["message"] as? String).map { String($0.prefix(maxMessage)) } ?? ""
            throw MCPError.server(code: code, message: text)
        }
        guard let result = object["result"] as? [String: Any] else { throw MCPError.malformed }
        return result
    }

    /// JSON-RPC ids may come back as numbers or strings.
    private static func matches(_ value: Any?, _ id: Int) -> Bool {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue == id }
        if let text = value as? String { return text == String(id) }
        return false
    }

    /// The JSON messages in the `data` of complete events of a stream (events end with a
    /// blank line); events that are not JSON, such as keep-alive comments, are skipped.
    static func events(_ body: Data) -> [Any] {
        let text = String(decoding: body, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var blocks = text.components(separatedBy: "\n\n")
        // The last block is complete only when the text ends with the blank line.
        blocks.removeLast()
        return blocks.compactMap { block in
            let data = block.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { $0.hasPrefix("data:") }
                .map { line -> Substring in
                    let value = line.dropFirst(5)
                    return value.first == " " ? value.dropFirst() : value
                }
                .joined(separator: "\n")
            guard !data.isEmpty else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(data.utf8))
        }
    }
}
