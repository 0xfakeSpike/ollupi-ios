import Foundation

/// A decoded JSON document, mirroring what the wire can carry.
///
/// The protocol schema folds free-form values (nullable timestamps, JSON
/// blobs) into this type so generated structs stay `Codable` without a
/// custom boxing layer.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

// MARK: - Accessors

extension JSONValue {
    public var objectValue: [String: JSONValue]? {
        if case let .object(object) = self { object } else { nil }
    }

    public var arrayValue: [JSONValue]? {
        if case let .array(array) = self { array } else { nil }
    }

    public var stringValue: String? {
        if case let .string(string) = self { string } else { nil }
    }

    public var intValue: Int? {
        switch self {
        case let .int(value): value
        case let .double(value) where value == value.rounded() && abs(value) < 9.2e18: Int(value)
        default: nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case let .int(value): Double(value)
        case let .double(value): value
        default: nil
        }
    }

    public var boolValue: Bool? {
        if case let .bool(value) = self { value } else { nil }
    }

    /// Subscript into an object member; nil for anything else.
    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    /// Subscript into an array element.
    public subscript(index: Int) -> JSONValue? {
        guard let array = arrayValue, array.indices.contains(index) else { return nil }
        return array[index]
    }

    public var isNull: Bool {
        if case .null = self { true } else { false }
    }
}

// MARK: - Parsing

extension JSONValue {
    /// Parses a JSON document from `data`.
    public static func parse(_ data: Data) throws -> JSONValue {
        let object = try JSONSerialization.jsonObject(with: data, options: [.allowFragments])
        return JSONValue(object: object)
    }

    /// Wraps a `JSONSerialization` object graph.
    init(object: Any) {
        switch object {
        case is NSNull:
            self = .null
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(array.map(JSONValue.init(object:)))
        case let dict as [String: Any]:
            var converted = [String: JSONValue](minimumCapacity: dict.count)
            for (key, value) in dict { converted[key] = JSONValue(object: value) }
            self = .object(converted)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                let value = number.doubleValue
                if value == value.rounded(), abs(value) < 9.2e18,
                   let integral = Int(exactly: value.rounded())
                {
                    self = .int(integral)
                } else {
                    self = .double(value)
                }
            }
        default:
            self = .null
        }
    }
}

// MARK: - Serializing

extension JSONValue {
    /// Encodes back to JSON. Top-level fragments are supported on Apple
    /// platforms, so `.null` and scalars encode fine.
    public func data(prettyPrinted: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        if prettyPrinted { encoder.outputFormatting = [.prettyPrinted, .sortedKeys] }
        return try encoder.encode(self)
    }

    /// Recursively drops object members whose value is `.null`, matching the
    /// omitempty shape the Go server expects for request params.
    public func strippingNulls() -> JSONValue {
        switch self {
        case let .array(array):
            return .array(array.map { $0.strippingNulls() })
        case let .object(object):
            let stripped = object.reduce(into: [String: JSONValue]()) { result, pair in
                if pair.value != .null { result[pair.key] = pair.value.strippingNulls() }
            }
            return .object(stripped)
        default:
            return self
        }
    }
}

// MARK: - Codable

extension JSONValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "value is not valid JSON"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

// MARK: - ExpressibleByLiterals

extension JSONValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

extension JSONValue: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self = .int(value) }
}

extension JSONValue: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) { self = .double(value) }
}

extension JSONValue: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}