// The arguments a tool takes: one flat object of typed, capped fields. The same value is
// the JSON Schema the model sees and the check `ToolCall.parse` runs, so the two never
// disagree.
import Foundation

/// The fields of a tool's arguments object. Unknown fields are always rejected.
public struct ToolSchema: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Text of at most `maxBytes` UTF-8 bytes.
        case string(maxBytes: Int)
        /// A whole number in `range`.
        case integer(ClosedRange<Int>)
        case boolean
        /// One of the listed words.
        case choice([String])
        /// A list of at most `maxCount` texts of at most `maxBytes` each. Each entry may
        /// also be an object with one `text` field: models write list items both ways.
        case texts(maxCount: Int, maxBytes: Int)
        /// Any JSON value whose compact form has at most `maxBytes` bytes and nests at most
        /// `ToolCall.maxDepth` deep: a field of an MCP tool the registry cannot type
        /// strictly. The server checks the rest.
        case value(maxBytes: Int)
    }

    public struct Field: Sendable, Equatable {
        public let name: String
        /// What the model reads about the field; empty sends no description.
        public let about: String
        public let kind: Kind
        public let required: Bool
        /// The field's JSON Schema as compact JSON text, sent instead of the one `kind`
        /// gives (an MCP server's own words and bounds); nil for the registry's tools.
        public let raw: String?

        public init(_ name: String, _ kind: Kind, required: Bool = false, about: String = "", raw: String? = nil) {
            self.name = name
            self.kind = kind
            self.required = required
            self.about = about
            self.raw = raw
        }
    }

    public let fields: [Field]

    public init(_ fields: [Field]) {
        self.fields = fields
    }

    public func field(_ name: String) -> Field? { fields.first { $0.name == name } }

    /// The JSON Schema of the arguments object, as providers take it.
    public var json: [String: Any] {
        var properties: [String: Any] = [:]
        for field in fields {
            if let raw = field.raw, let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
                properties[field.name] = object
                continue
            }
            var property: [String: Any]
            switch field.kind {
            case .string: property = ["type": "string"]
            case .integer: property = ["type": "integer"]
            case .boolean: property = ["type": "boolean"]
            case let .choice(words): property = ["type": "string", "enum": words]
            case .texts: property = ["type": "array", "items": ["type": "string"]]
            case .value: property = [:]
            }
            if !field.about.isEmpty { property["description"] = field.about }
            properties[field.name] = property
        }
        return [
            "type": "object",
            "properties": properties,
            "required": fields.filter(\.required).map(\.name),
            "additionalProperties": false,
        ]
    }
}

/// How a tool is offered to the model: its name, words and schema.
public struct ToolSpec: Sendable, Equatable {
    public let name: String
    public let description: String
    public let schema: ToolSchema

    public init(name: String, description: String, schema: ToolSchema) {
        self.name = name
        self.description = description
        self.schema = schema
    }

    /// One entry of the Chat Completions `tools` array.
    public var value: [String: Any] {
        ["type": "function", "function": ["name": name, "description": description, "parameters": schema.json] as [String: Any]]
    }
}
