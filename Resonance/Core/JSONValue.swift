import Foundation

/// Any JSON value, for the parts of the API that are open-ended (an edit's previous value,
/// a remote command's action).
nonisolated enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var boolValue: Bool? { if case .bool(let b) = self { b } else { nil } }
    var doubleValue: Double? { if case .number(let n) = self { n } else { nil } }
    var intValue: Int? { doubleValue.map { Int($0) } }
    var arrayValue: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var isNull: Bool { self == .null }

    /// A short human form for notes ("“Road trip”", "liked", "nothing").
    var display: String {
        switch self {
        case .null: "nothing"
        case .bool(let b): b ? "yes" : "no"
        case .number(let n): n == n.rounded() ? String(Int(n)) : String(n)
        case .string(let s): "“\(s)”"
        case .array(let a): a.count == 1 ? "1 item" : "\(a.count) items"
        case .object: "a change"
        }
    }
}
