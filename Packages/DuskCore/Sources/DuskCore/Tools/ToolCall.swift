// A call of a native tool as the model wrote it, checked against the tool's schema before
// anything runs. The model's JSON is untrusted input: one flat object, known fields only,
// every value typed and capped (CWE-20).
import Foundation

/// A checked value of one argument.
public enum ToolValue: Sendable, Equatable {
    case string(String)
    case integer(Int)
    case boolean(Bool)
    case texts([String])
}

/// The checked arguments of a call. Absent optional fields (and fields sent as null) are
/// missing here.
public struct ToolArguments: Sendable, Equatable {
    public let values: [String: ToolValue]

    public init(_ values: [String: ToolValue] = [:]) {
        self.values = values
    }

    public func string(_ name: String) -> String? {
        if case let .string(value)? = values[name] { return value }
        return nil
    }

    public func integer(_ name: String) -> Int? {
        if case let .integer(value)? = values[name] { return value }
        return nil
    }

    public func boolean(_ name: String) -> Bool? {
        if case let .boolean(value)? = values[name] { return value }
        return nil
    }

    public func texts(_ name: String) -> [String]? {
        if case let .texts(value)? = values[name] { return value }
        return nil
    }
}

public struct ToolCall: Sendable, Equatable {
    /// The most bytes of arguments JSON a call may carry (`write_file` content included).
    public static let maxArgumentBytes = 1_200_000

    public let tool: String
    public let arguments: ToolArguments

    /// Check `raw` (the call's `arguments` JSON) against `tool.schema`. An empty `raw` is
    /// an empty object. Throws `ToolFailure` naming the first problem, for the model.
    public static func parse(_ raw: String, for tool: any AgentTool) throws -> ToolCall {
        guard raw.utf8.count <= maxArgumentBytes else {
            throw ToolFailure("the arguments are larger than \(maxArgumentBytes) bytes")
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: Data((text.isEmpty ? "{}" : text).utf8))
        } catch {
            throw ToolFailure("the arguments are not valid JSON")
        }
        guard let object = parsed as? [String: Any] else { throw ToolFailure("the arguments must be a JSON object") }
        let schema = tool.schema
        if let unknown = object.keys.sorted().first(where: { schema.field($0) == nil }) {
            throw ToolFailure("unknown argument \"\(String(unknown.prefix(64)))\"; the arguments are "
                + schema.fields.map(\.name).joined(separator: ", "))
        }
        var values: [String: ToolValue] = [:]
        for field in schema.fields {
            guard let value = object[field.name], !(value is NSNull) else {
                if field.required { throw ToolFailure("\"\(field.name)\" is required") }
                continue
            }
            values[field.name] = try check(value, field)
        }
        return ToolCall(tool: tool.name, arguments: ToolArguments(values))
    }

    private static func check(_ value: Any, _ field: ToolSchema.Field) throws -> ToolValue {
        let name = field.name
        switch field.kind {
        case let .string(maxBytes):
            guard let text = value as? String else { throw ToolFailure("\"\(name)\" must be a string") }
            guard text.utf8.count <= maxBytes else { throw ToolFailure("\"\(name)\" is longer than \(maxBytes) bytes") }
            return .string(text)
        case let .integer(range):
            guard let number = value as? NSNumber, !isBoolean(number), let integer = Int(exactly: number.doubleValue)
            else { throw ToolFailure("\"\(name)\" must be a whole number") }
            guard range.contains(integer) else {
                throw ToolFailure("\"\(name)\" must be from \(range.lowerBound) to \(range.upperBound)")
            }
            return .integer(integer)
        case .boolean:
            guard let number = value as? NSNumber, isBoolean(number) else { throw ToolFailure("\"\(name)\" must be true or false") }
            return .boolean(number.boolValue)
        case let .choice(words):
            guard let word = value as? String, words.contains(word) else {
                throw ToolFailure("\"\(name)\" must be one of " + words.joined(separator: ", "))
            }
            return .string(word)
        case let .texts(maxCount, maxBytes):
            guard let list = value as? [Any] else { throw ToolFailure("\"\(name)\" must be a list of strings") }
            guard list.count <= maxCount else { throw ToolFailure("\"\(name)\" has more than \(maxCount) entries") }
            let texts = try list.map { entry -> String in
                let text = entry as? String ?? ((entry as? [String: Any]).flatMap { $0.count == 1 ? $0["text"] as? String : nil })
                guard let text else { throw ToolFailure("each entry of \"\(name)\" must be a string") }
                guard text.utf8.count <= maxBytes else { throw ToolFailure("an entry of \"\(name)\" is longer than \(maxBytes) bytes") }
                return text
            }
            return .texts(texts)
        }
    }

    /// JSONSerialization reads `true` and `1` both as NSNumber; only the boolean has the
    /// CFBoolean type.
    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
