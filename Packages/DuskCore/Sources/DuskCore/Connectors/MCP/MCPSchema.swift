// An MCP tool's `inputSchema` (JSON Schema from the server) as the registry's strict
// `ToolSchema`: one flat object of known fields. Strings, whole numbers, booleans, enums and
// lists of strings are typed and capped like the built-in tools; any other field (numbers,
// objects, other lists) takes any JSON value within a size and depth cap and keeps the
// server's own schema for the model. Unknown fields are refused, as for every tool.
import Foundation

enum MCPSchema {
    /// The most bytes of a tool's schema JSON; a larger tool is not offered.
    static let maxBytes = 16 * 1024
    static let maxFields = 32
    /// Caps of what the model may send for one field.
    static let maxString = 64 * 1024
    static let maxValue = 32 * 1024
    static let maxList = 256
    static let maxChoices = 64
    /// The largest whole number JSON carries exactly.
    static let maxInteger = 1 << 53

    /// The registry schema, or nil for one that is not an object schema, is too large or has
    /// too many fields.
    static func convert(_ schema: Any?) -> ToolSchema? {
        guard let schema = schema as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: schema), data.count <= maxBytes else { return nil }
        if let type = schema["type"] as? String, type != "object" { return nil }
        let properties = schema["properties"] as? [String: Any] ?? [:]
        guard properties.count <= maxFields else { return nil }
        let required = Set(schema["required"] as? [String] ?? [])
        var fields: [ToolSchema.Field] = []
        for name in properties.keys.sorted() {
            guard !name.isEmpty, name.utf8.count <= 128, let property = properties[name] as? [String: Any] else { return nil }
            fields.append(field(name, property, required: required.contains(name)))
        }
        return ToolSchema(fields)
    }

    private static func field(_ name: String, _ property: [String: Any], required: Bool) -> ToolSchema.Field {
        ToolSchema.Field(name, kind(property), required: required, raw: raw(property))
    }

    /// The strictest kind the property allows; `.value` when the registry has none for it.
    static func kind(_ property: [String: Any]) -> ToolSchema.Kind {
        if property["$ref"] != nil { return .value(maxBytes: maxValue) }
        switch property["type"] as? String {
        case "string":
            if let words = property["enum"] as? [String], !words.isEmpty, words.count <= maxChoices,
               words.allSatisfy({ $0.utf8.count <= 256 }) {
                return .choice(words)
            }
            let length = (property["maxLength"] as? NSNumber)?.intValue ?? maxString
            return .string(maxBytes: min(max(length, 1), maxString / 4) * 4)
        case "integer":
            let lower = bound(property["minimum"], .up) ?? -maxInteger
            let upper = bound(property["maximum"], .down) ?? maxInteger
            return lower <= upper ? .integer(lower...upper) : .value(maxBytes: 64)
        case "boolean":
            return .boolean
        case "array":
            guard let items = property["items"] as? [String: Any], items["type"] as? String == "string",
                  items["enum"] == nil else { return .value(maxBytes: maxValue) }
            let count = (property["maxItems"] as? NSNumber)?.intValue ?? maxList
            return .texts(maxCount: min(max(count, 0), maxList), maxBytes: 4096)
        default:
            return .value(maxBytes: maxValue)
        }
    }

    /// A finite bound rounded inward and clamped to what JSON carries exactly.
    private static func bound(_ value: Any?, _ rule: FloatingPointRoundingRule) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
            return nil
        }
        let limit = Double(maxInteger)
        return Int(min(max(number.doubleValue.rounded(rule), -limit), limit))
    }

    /// The property's schema as the model sees it: the server's, compact. A `$ref` cannot
    /// be followed outside its document, so such a field shows only its description.
    private static func raw(_ property: [String: Any]) -> String? {
        var shown = property
        if property["$ref"] != nil {
            shown = property["description"].map { ["description": $0] } ?? [:]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: shown, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
