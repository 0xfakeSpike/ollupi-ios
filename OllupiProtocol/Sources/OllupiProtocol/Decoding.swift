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