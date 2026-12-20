// Plain JSON or SSE answers of Chat Completions.
import Foundation

enum Response {
    /// The most a response body may hold.
    static let max = 4 * 1024 * 1024

    /// The whole body as JSON, at most `max` bytes.
    static func jsonBody(_ bytes: URLSession.AsyncBytes) async throws -> Any {
        var data = [UInt8]()
        do {
            for try await byte in bytes {
                guard data.count < max else { throw DuskError.tooLarge }
                data.append(byte)
            }
        } catch {
            throw Transport.map(error)
        }
        do {
            return try JSONSerialization.jsonObject(with: Data(data), options: [.fragmentsAllowed])
        } catch {
            throw DuskError.streamFailed
        }
    }

    /// One round's answer: its text and the tool calls in index order. A nil call is an
    /// index the stream skipped.
    struct Completion {
        var text = ""
        var calls: [[String: Any]?] = []

        /// Handles one SSE line; true at `data: [DONE]`.
        mutating func line(_ line: [UInt8], _ handlers: CompletionHandlers) async throws -> Bool {
            guard let text = String(bytes: line, encoding: .utf8) else { throw DuskError.streamFailed }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { return false }
            let data = trimmed.dropFirst("data:".count)
            if data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
                return true
            }
            guard let value = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
                throw DuskError.streamFailed
            }
            if let error = value["error"], !(error is NSNull) {
                throw DuskError.generation
            }
            await Response.meter(value, handlers)
            let choices = value["choices"] as? [Any]
            let delta = (choices?.first as? [String: Any])?["delta"] as? [String: Any]
            if let thought = (delta?["reasoning_content"] ?? delta?["reasoning"]) as? String, !thought.isEmpty {
                await handlers.event(.reasoning(thought))
            }
            if let content = delta?["content"] as? String, !content.isEmpty {
                self.text += content
                await handlers.event(.delta(content))
                try Task.checkCancellation()
            }
            if let calls = delta?["tool_calls"] as? [Any] {
                for (position, value) in calls.enumerated() {
                    let call = value as? [String: Any] ?? [:]
                    if call["index"] != nil, JSON.unsigned(call["index"]) == nil { throw DuskError.invalidCommand }
                    let index = JSON.unsigned(call["index"]) ?? UInt64(position)
                    guard index <= 65535 else { throw DuskError.invalidCommand }
                    if let type = call["type"] as? String, type != "function" { throw DuskError.unknownTool }
                    let at = Int(index)
                    if at >= self.calls.count {
                        self.calls.append(contentsOf: [[String: Any]?](repeating: nil, count: at + 1 - self.calls.count))
                    }
                    var dest = self.calls[at] ?? [
                        "type": "function", "id": "",
                        "function": ["name": "", "arguments": ""] as [String: Any],
                    ]
                    if let id = call["id"] as? String, !id.isEmpty {
                        if let previous = dest["id"] as? String, !previous.isEmpty, previous != id {
                            throw DuskError.invalidCommand
                        }
                        dest["id"] = id
                    }
                    let fragment = call["function"] as? [String: Any]
                    var function = dest["function"] as? [String: Any] ?? [:]
                    for field in ["name", "arguments"] {
                        if field == "arguments", let object = fragment?[field] as? [String: Any] {
                            guard function[field] as? String == "" else { throw DuskError.invalidCommand }
                            function[field] = JSON.string(object)
                        } else if let piece = fragment?[field] as? String {
                            function[field] = (function[field] as? String ?? "") + piece
                        }
                    }
                    dest["function"] = function
                    self.calls[at] = dest
                }
            }
            return false
        }
    }

    static func meter(_ value: [String: Any], _ handlers: CompletionHandlers) async {
        let usage = value["usage"] as? [String: Any]
        if let input = JSON.unsigned(usage?["prompt_tokens"]), let output = JSON.unsigned(usage?["completion_tokens"]) {
            await handlers.event(.meter(input: Int(clamping: input), output: Int(clamping: output)))
        }
    }

    /// Some compatible providers return an object instead of a JSON-encoded string.
    /// Normalize it for validation and for the assistant message echoed on the next round.
    static func normalizedCall(_ value: Any) -> [String: Any]? {
        guard var call = value as? [String: Any] else { return nil }
        if var function = call["function"] as? [String: Any], let args = function["arguments"] as? [String: Any] {
            function["arguments"] = JSON.string(args)
            call["function"] = function
        }
        return call
    }

    /// Reads one round: SSE when the server says `text/event-stream`, plain JSON otherwise.
    static func read(_ bytes: URLSession.AsyncBytes, _ response: HTTPURLResponse,
                     _ handlers: CompletionHandlers) async throws -> Completion {
        let stream = response.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/event-stream") ?? false
        if !stream {
            let data = try await jsonBody(bytes) as? [String: Any] ?? [:]
            await meter(data, handlers)
            let choices = data["choices"] as? [Any]
            let message = (choices?.first as? [String: Any])?["message"] as? [String: Any]
            let calls = (message?["tool_calls"] as? [Any])?.map { normalizedCall($0) } ?? []
            return Completion(text: message?["content"] as? String ?? "", calls: calls)
        }
        var result = Completion()
        var buffer = [UInt8]()
        var size = 0
        do {
            for try await byte in bytes {
                size += 1
                guard size <= max else { throw DuskError.tooLarge }
                if byte == 0x0A {
                    if try await result.line(buffer, handlers) {
                        return result
                    }
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    buffer.append(byte)
                }
            }
        } catch {
            throw Transport.map(error)
        }
        guard try await result.line(buffer, handlers) else { throw DuskError.streamFailed }
        return result
    }
}
