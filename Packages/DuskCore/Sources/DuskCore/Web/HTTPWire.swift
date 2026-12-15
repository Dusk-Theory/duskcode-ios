// HTTP/1.1 on the wire, as `WebClient` speaks it over its own connection: one GET or POST per
// connection ("Connection: close"), identity encoding only, and every part of the answer
// read with a cap (head, header count, chunk lines, trailers, body).
import Foundation

/// The status line and headers of an answer.
struct HTTPHead: Sendable, Equatable {
    var status: Int
    /// Names lowercased, in arrival order.
    var headers: [(name: String, value: String)]

    static func == (a: HTTPHead, b: HTTPHead) -> Bool {
        a.status == b.status && a.headers.map(\.name) == b.headers.map(\.name) && a.headers.map(\.value) == b.headers.map(\.value)
    }

    /// The first value of `name` (lowercase).
    func value(_ name: String) -> String? { headers.first { $0.name == name }?.value }

    /// Every value of `name`, comma lists split.
    func values(_ name: String) -> [String] {
        headers.filter { $0.name == name }
            .flatMap { $0.value.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// The media type, lowercased without parameters; "" without one.
    var mediaType: String {
        (value("content-type") ?? "").split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    /// The `charset` parameter of the content type, lowercased.
    var charset: String? {
        for parameter in (value("content-type") ?? "").split(separator: ";").dropFirst() {
            let pair = parameter.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].lowercased() == "charset" {
                return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
            }
        }
        return nil
    }

    /// How the body is delimited. `malformed` for framings an identity GET never gets.
    func framing() throws -> BodyFraming {
        let encodings = values("transfer-encoding")
        if !encodings.isEmpty {
            guard encodings == ["chunked"] else { throw WebError.malformed }
            return .chunked
        }
        let lengths = Set(values("content-length"))
        guard lengths.count <= 1 else { throw WebError.malformed }
        if let text = lengths.first {
            guard text.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(text.prefix(18)), text.count <= 18 else {
                throw WebError.malformed
            }
            return .length(length)
        }
        return .close
    }
}

enum BodyFraming: Equatable {
    case length(Int)
    case chunked
    case close
}

enum HTTPWire {
    static let maxHead = 32 * 1024
    static let maxHeaders = 128

    /// The bytes of a request for `target` (path and query, already percent-encoded): a GET,
    /// or with `body` a POST of it with its length.
    static func request(target: String, host: String, headers: [(String, String)], body: Data? = nil) throws -> Data {
        guard target.hasPrefix("/"), target.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { throw WebError.invalidURL }
        var text = "\(body == nil ? "GET" : "POST") \(target) HTTP/1.1\r\nHost: \(host)\r\n"
        for (name, value) in headers {
            // A header from a caller never splits the request (CWE-113).
            guard !name.isEmpty, name.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != UInt8(ascii: ":") }),
                  !value.utf8.contains(where: { $0 == 0x0D || $0 == 0x0A || $0 == 0 }) else { throw WebError.invalidURL }
            text += "\(name): \(value)\r\n"
        }
        if let body { text += "Content-Length: \(body.count)\r\n" }
        text += "Accept-Encoding: identity\r\nConnection: close\r\n\r\n"
        return Data(text.utf8) + (body ?? Data())
    }

    /// The head and where the body starts, or nil while the head is incomplete.
    static func head(_ data: Data) throws -> (HTTPHead, Int)? {
        let terminator = Data("\r\n\r\n".utf8)
        guard let end = data.range(of: terminator) else {
            if data.count > maxHead { throw WebError.malformed }
            return nil
        }
        guard end.lowerBound - data.startIndex <= maxHead else { throw WebError.malformed }
        let text = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard start.count >= 2, start[0] == "HTTP/1.1" || start[0] == "HTTP/1.0",
              start[1].count == 3, let status = Int(start[1]), (100...599).contains(status) else { throw WebError.malformed }
        guard lines.count <= maxHeaders else { throw WebError.malformed }
        var headers: [(String, String)] = []
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                  !line[..<colon].contains(where: \.isWhitespace) else { throw WebError.malformed }
            headers.append((line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
        }
        return (HTTPHead(status: status, headers: headers.map { (name: $0.0, value: $0.1) }), end.upperBound - data.startIndex)
    }
}

/// A body read as it arrives, never past `max` bytes of content.
struct BodyReader {
    private enum Chunk {
        case size([UInt8])
        case data(Int)
        case dataEnd
        case trailer(line: Int, total: Int)
        case done
    }

    let framing: BodyFraming
    let max: Int
    private(set) var body = Data()
    private var chunk = Chunk.size([])

    init(framing: BodyFraming, max: Int) throws {
        if case let .length(length) = framing, length > max { throw WebError.tooLarge }
        self.framing = framing
        self.max = max
    }

    /// Whether the whole body is in; later bytes are ignored.
    var complete: Bool {
        switch framing {
        case let .length(length): body.count >= length
        case .chunked: if case .done = chunk { true } else { false }
        case .close: false
        }
    }

    mutating func feed(_ bytes: Data) throws {
        switch framing {
        case let .length(length):
            body.append(bytes.prefix(length - body.count))
        case .close:
            guard bytes.count <= max - body.count else { throw WebError.tooLarge }
            body.append(bytes)
        case .chunked:
            try feedChunked(bytes)
        }
    }

    /// The body once the connection closed; `malformed` when it stopped short.
    func finish() throws -> Data {
        switch framing {
        case .close: return body
        case .length, .chunked:
            guard complete else { throw WebError.malformed }
            return body
        }
    }

    private mutating func feedChunked(_ bytes: Data) throws {
        var index = bytes.startIndex
        while index < bytes.endIndex {
            switch chunk {
            case var .size(line):
                let byte = bytes[index]
                index += 1
                if byte == 0x0A {
                    if line.last == 0x0D { line.removeLast() }
                    let digits = line.prefix { $0 != UInt8(ascii: ";") }
                    guard !digits.isEmpty, digits.count <= 8,
                          let size = Int(String(decoding: digits, as: UTF8.self).trimmingCharacters(in: .whitespaces), radix: 16)
                    else { throw WebError.malformed }
                    if size == 0 {
                        chunk = .trailer(line: 0, total: 0)
                    } else {
                        guard size <= max - body.count else { throw WebError.tooLarge }
                        chunk = .data(size)
                    }
                } else {
                    guard line.count < 1024 else { throw WebError.malformed }
                    line.append(byte)
                    chunk = .size(line)
                }
            case let .data(remaining):
                let take = min(remaining, bytes.endIndex - index)
                body.append(bytes[index..<index + take])
                index += take
                chunk = remaining == take ? .dataEnd : .data(remaining - take)
            case .dataEnd:
                let byte = bytes[index]
                index += 1
                if byte == 0x0A { chunk = .size([]) } else if byte != 0x0D { throw WebError.malformed }
            case let .trailer(line, total):
                let byte = bytes[index]
                index += 1
                guard total < 8192 else { throw WebError.malformed }
                if byte == 0x0A {
                    chunk = line == 0 ? .done : .trailer(line: 0, total: total + 1)
                } else if byte == 0x0D {
                    chunk = .trailer(line: line, total: total + 1)
                } else {
                    chunk = .trailer(line: line + 1, total: total + 1)
                }
            case .done:
                return
            }
        }
    }
}
