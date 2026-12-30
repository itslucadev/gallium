import Core
import Foundation

/// Reading what agents and servers send. Everything is optional, because nothing they send is trusted.
extension JSONValue {
    /// Nil if the data is not exactly one JSON value.
    init?(_ data: Data) {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        self = value
    }

    subscript(key: String) -> JSONValue? {
        guard case .object(let fields) = self, let value = fields[key], value != .null else { return nil }
        return value
    }

    var text: String? { if case .string(let value) = self { value } else { nil } }
    var flag: Bool? { if case .bool(let value) = self { value } else { nil } }
    var items: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    var fields: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
    var integer: Int? { if case .number(let value) = self { Int(exactly: value) } else { nil } }
    /// Written out first, because a direct conversion would show rounding errors.
    var decimal: Decimal? { if case .number(let value) = self { Decimal(string: String(value)) } else { nil } }

    /// On one line.
    var encoded: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        // Only a number that is not finite can fail, and JSON input holds none.
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    var encodedText: String { String(decoding: encoded, as: UTF8.self) }

    static func text(_ value: String) -> JSONValue { .object(["type": .string("text"), "text": .string(value)]) }
}
