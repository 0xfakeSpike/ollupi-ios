import Foundation

/// Encoder/decoder factories for the wire types.
///
/// The Go server emits RFC 3339 timestamps, with and without fractional
/// seconds depending on the field, so decoding tries both. Encoding always
/// uses fractional seconds, which RFC 3339 parsers accept everywhere.
public enum ProtocolCoding {
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plain = Date.ISO8601FormatStyle()

    /// A decoder for the generated protocol types.
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = (try? fractional.parse(text)) ?? (try? plain.parse(text)) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "cannot parse date \"\(text)\" as RFC 3339"
            )
        }
        return decoder
    }

    /// An encoder for the generated protocol types.
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(fractional.format(date))
        }
        return encoder
    }
}

extension JSONDecoder {
    public static func makeProtocolDecoder() -> JSONDecoder {
        ProtocolCoding.makeDecoder()
    }
}

extension JSONEncoder {
    public static func makeProtocolEncoder() -> JSONEncoder {
        ProtocolCoding.makeEncoder()
    }
}

extension WorkspaceListResult {
    // Gateways can still list retired workspace kinds (e.g. "radar") from
    // older databases. Skip only unsupported kinds, never malformed rows.
    public init(from decoder: Decoder) throws {
        enum Key: CodingKey { case data, seq, kind }
        let result = try decoder.container(keyedBy: Key.self)
        let seq = try result.decode(Int.self, forKey: .seq)
        var rows = try result.nestedUnkeyedContainer(forKey: .data)
        var workspaces: [WorkspaceRow] = []
        while !rows.isAtEnd {
            let row = try rows.superDecoder()
            let fields = try row.container(keyedBy: Key.self)
            let kind = try fields.decode(String.self, forKey: .kind)
            guard WorkspaceKind(rawValue: kind) != nil else { continue }
            workspaces.append(try WorkspaceRow(from: row))
        }
        self.init(data: workspaces, seq: seq)
    }
}
