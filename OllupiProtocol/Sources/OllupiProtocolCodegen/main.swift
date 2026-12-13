// OllupiProtocolCodegen
//
// Reads the Ollupi gateway contract (protocol.schema.json) and emits
// Swift Codable types into Sources/OllupiProtocol/Generated/Generated.swift.
//
// The schema uses a deliberately small syntax surface:
//   - $ref: "#/$defs/Name"
//   - anyOf: [<null>, <schema>]        (nullable references)
//   - type: ["null", "<scalar>"]       (nullable scalars)
//   - string enums
//   - object with properties / additionalProperties (free maps)
//   - arrays with $ref or inline scalar items
//   - format: "date-time"              (mapped to Date)
//   - bare `true`                      (free-form JSON, mapped to JSONValue)
//
// Usage: OllupiProtocolCodegen <schema.json> <output.swift>

import Foundation
import CryptoKit

// MARK: - Input

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: OllupiProtocolCodegen <schema.json> <output.swift>\n".utf8))
    exit(64)
}
let schemaPath = arguments[1]
let outputPath = arguments[2]

guard let schemaData = FileManager.default.contents(atPath: schemaPath) else {
    FileHandle.standardError.write(Data("cannot read schema at \(schemaPath)\n".utf8))
    exit(66)
}
let schemaSHA256 = SHA256.hash(data: schemaData).map { String(format: "%02x", $0) }.joined()

guard
    let root = (try? JSONSerialization.jsonObject(with: schemaData)) as? [String: Any],
    let defs = root["$defs"] as? [String: [String: Any]]
else {
    FileHandle.standardError.write(Data("schema has no $defs object\n".utf8))
    exit(65)
}

// MARK: - Naming

/// Generated names that collide with Swift standard library types.
let renames: [String: String] = [
    "Result": "ToolResult",
]

func swiftName(_ name: String) -> String {
    renames[name] ?? name
}

let swiftKeywords: Set<String> = [
    "default", "description", "repeat", "where", "subscript", "Type", "Protocol",
    "Self", "operator", "inout", "some", "any", "left", "right", "get", "set",
    "willSet", "didSet", "true", "false", "nil", "continue", "break", "return",
    "throws", "rethrows", "catch", "init", "deinit", "func", "var", "let",
    "class", "struct", "enum", "extension", "import", "associatedtype",
]

func escape(_ identifier: String) -> String {
    swiftKeywords.contains(identifier) ? "`\(identifier)`" : identifier
}

/// "full-main-agent" -> "fullMainAgent" (valid identifier, raw value kept).
func enumCaseName(_ raw: String) -> String {
    let parts = raw.split(separator: "-").map(String.init)
    guard parts.count > 1, let first = parts.first else { return escape(raw) }
    let camel = parts.dropFirst()
        .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        .joined()
        .withFirstLetterLowered(first: first)
    return escape(camel)
}

/// "item/tool/requestUserInput" -> "itemToolRequestUserInput"
func constantName(_ method: String) -> String {
    let parts = method.split(separator: "/").map(String.init)
    guard let first = parts.first else { return method }
    return (parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined())
        .withFirstLetterLowered(first: first)
}

extension String {
    func withFirstLetterLowered(first: String) -> String {
        first.prefix(1).lowercased() + first.dropFirst() + self
    }
}

// MARK: - Type rendering

func renderType(_ schema: Any) -> String {
    // Bare `true`: free-form JSON.
    if let flag = schema as? Bool {
        return flag ? "JSONValue" : "Never"
    }
    guard let dict = schema as? [String: Any] else { return "JSONValue" }

    if let ref = dict["$ref"] as? String {
        let name = ref.split(separator: "/").last.map(String.init) ?? ref
        return swiftName(name)
    }

    if let anyOf = dict["anyOf"] as? [[String: Any]] {
        var nulls = 0
        var others: [String] = []
        for branch in anyOf {
            if let t = branch["type"] as? String, t == "null" {
                nulls += 1
            } else if let t = branch["type"] as? [String], t.contains("null"), t.count == 1 {
                nulls += 1
            } else if rendersNull(branch) {
                nulls += 1
            } else {
                others.append(renderType(branch))
            }
        }
        if others.count == 1 {
            let base = others[0]
            return nulls > 0 ? OptionalSyntax.wrap(base) : base
        }
        if others.isEmpty {
            return nulls > 0 ? "JSONValue?" : "JSONValue"
        }
        // Union of several non-null branches: no faithful Swift type.
        return "JSONValue"
    }

    let typeList: [String]
    if let arr = dict["type"] as? [String] {
        typeList = arr
    } else if let single = dict["type"] as? String {
        typeList = [single]
    } else {
        return "JSONValue"
    }

    if typeList.contains("object") {
        if dict["properties"] is [String: Any] {
            // A standalone free-form object definition is declared as a struct
            // or map typealias by the caller; here it can only appear as a
            // property type, which always has `properties`.
            return "JSONValue"
        }
        return renderMap(dict)
    }

    if typeList.contains("array") {
        if let items = dict["items"] {
            return "[\(renderType(items))]"
        }
        return "[JSONValue]"
    }

    switch typeList.first {
    case "string":
        if dict["format"] as? String == "date-time" { return "Date" }
        return "String"
    case "integer":
        return "Int"
    case "number":
        return "Double"
    case "boolean":
        return "Bool"
    case "null":
        return "JSONValue?"
    default:
        return "JSONValue"
    }
}

/// anyOf branches that are just `null` (bare string or {"type": "null"}).
func rendersNull(_ branch: Any) -> Bool {
    if let s = branch as? String { return s == "null" }
    if let d = branch as? [String: Any], let t = d["type"] as? String { return t == "null" }
    return false
}

func renderMap(_ dict: [String: Any]) -> String {
    guard let additional = dict["additionalProperties"] else {
        return "[String: JSONValue]"
    }
    if let flag = additional as? Bool {
        return flag ? "[String: JSONValue]" : "JSONValue"
    }
    if let inner = additional as? [String: Any] {
        return "[String: \(renderType(inner))]"
    }
    return "[String: JSONValue]"
}

enum OptionalSyntax {
    /// Wraps a rendered type in Option, collapsing an existing Optional.
    static func wrap(_ type: String) -> String {
        type.hasSuffix("?") ? type : "\(type)?"
    }
}

// MARK: - Declarations

struct Property {
    let name: String
    let swiftType: String
    let required: Bool
}

struct Declaration {
    enum Kind {
        case stringEnum(name: String, cases: [String])
        case object(name: String, properties: [Property])
        case typeAlias(name: String, target: String)
    }
    let kind: Kind
    let order: Int
}

var declarations: [Declaration] = []
var order = 0

for (name, def) in defs.sorted(by: { $0.key < $1.key }) {
    order += 1
    let typeList = def["type"] as? [String] ?? (def["type"] as? String).map { [$0] } ?? []

    // String enum.
    if typeList == ["string"], let cases = def["enum"] as? [String] {
        declarations.append(Declaration(kind: .stringEnum(name: swiftName(name), cases: cases), order: order))
        continue
    }

    // Object with properties -> struct.
    if typeList.contains("object"), let properties = def["properties"] as? [String: Any] {
        let requiredSet = Set(def["required"] as? [String] ?? [])
        let rendered = properties.map { (propName, propSchema) -> Property in
            let base = renderType(propSchema)
            let isRequired = requiredSet.contains(propName)
            return Property(
                name: propName,
                swiftType: isRequired ? base : OptionalSyntax.wrap(base),
                required: isRequired
            )
        }
        .sorted { $0.name < $1.name }
        declarations.append(Declaration(kind: .object(name: swiftName(name), properties: rendered), order: order))
        continue
    }

    // Anything else (free maps, nullable refs, scalars) -> typealias.
    declarations.append(Declaration(kind: .typeAlias(name: swiftName(name), target: renderType(def)), order: order))
}

// MARK: - Emitting

var out = ""
@MainActor
func emit(_ line: String = "") {
    out += line + "\n"
}

emit("// Generated by OllupiProtocolCodegen from contract/protocol.schema.json.")
emit("// Do not edit by hand; regenerate with:")
emit("//   swift run -c release OllupiProtocolCodegen \\")
emit("//     contract/protocol.schema.json Sources/OllupiProtocol/Generated/Generated.swift")
emit("//")
emit("// Contract sha256: \(schemaSHA256)")
emit("")
emit("import Foundation")
emit("")

// Enums first, then typealiases, then structs: alphabetical by definition name
// keeps diffs stable; Swift does not care about ordering.
for declaration in declarations.sorted(by: { $0.order < $1.order }) {
    switch declaration.kind {
    case let .stringEnum(name, cases):
        emit("// swift-mark: \(name)")
        emit("public enum \(name): String, Codable, Hashable, Sendable, CaseIterable {")
        for testCase in cases {
            let identifier = enumCaseName(testCase)
            if identifier == testCase {
                emit("    case \(identifier)")
            } else {
                emit("    case \(identifier) = \"\(testCase)\"")
            }
        }
        emit("}")
        emit("")

    case let .typeAlias(name, target):
        emit("public typealias \(name) = \(target)")
        emit("")

    case let .object(name, properties):
        emit("// swift-mark: \(name)")
        emit("public struct \(name): Codable, Hashable, Sendable {")
        for property in properties {
            emit("    public var \(escape(property.name)): \(property.swiftType)")
        }
        emit("")
        emit("    public init(")
        for (index, property) in properties.enumerated() {
            let comma = index == properties.count - 1 ? "" : ","
            let defaultValue = property.swiftType.hasSuffix("?") ? " = nil" : ""
            emit("        \(escape(property.name)): \(property.swiftType)\(defaultValue)\(comma)")
        }
        emit("    ) {")
        for property in properties {
            emit("        self.\(escape(property.name)) = \(escape(property.name))")
        }
        emit("    }")
        emit("")
        emit("    private enum CodingKeys: String, CodingKey {")
        for property in properties {
            emit("        case \(escape(property.name))")
        }
        emit("    }")
        emit("}")
        emit("")
    }
}

// MARK: - Method name constants

func constantsSection(_ title: String, _ sectionName: String) -> String {
    guard let section = root[sectionName] as? [String: Any] else { return "" }
    var lines = ""
    lines += "// MARK: - \(title)\n"
    lines += "public enum \(sectionName.prefix(1).uppercased())\(sectionName.dropFirst())Name {\n"
    for method in section.keys.sorted() {
        lines += "    public static let \(constantName(method)) = \"\(method)\"\n"
    }
    lines += "}\n\n"
    return lines
}

emit(constantsSection("Methods", "methods"))
emit(constantsSection("Notifications", "notifications"))
emit(constantsSection("Server requests", "serverRequests"))
emit(constantsSection("Client notifications", "clientNotifications"))

// MARK: - Write

let outputDirectory = (outputPath as NSString).deletingLastPathComponent
try? FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)
try out.write(toFile: outputPath, atomically: true, encoding: .utf8)
print("wrote \(outputPath) (\(declarations.count) declarations, contract sha256 \(schemaSHA256))")