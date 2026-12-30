import Foundation

/// What a GGUF file says about itself, read from its beginning. The file comes from anybody, so nothing in it is
/// believed: lengths are compared with what is there.
public struct GGUFHeader: Sendable {
    /// For example `general.architecture`.
    public let texts: [String: String]
    /// Everything that is set to true. Numbers and lists are skipped.
    public let flags: Set<String>

    /// Nil if it is no GGUF file. What lies behind the end of the data is missing.
    public init?(_ data: Data) {
        var reader = Reader(data)
        guard reader.bytes(4) == Data("GGUF".utf8), let version = reader.number(UInt32.self), version >= 2,
            reader.number(UInt64.self) != nil, let count = reader.number(UInt64.self)
        else { return nil }
        var texts: [String: String] = [:]
        var flags: Set<String> = []
        for _ in 0..<min(count, 10_000) {
            guard let key = reader.text(), let kind = reader.number(UInt32.self) else { break }
            if kind == Reader.text {
                guard let value = reader.text() else { break }
                texts[key] = value
            } else if kind == Reader.flag {
                guard let value = reader.number(UInt8.self) else { break }
                if value != 0 { flags.insert(key) }
            } else if !reader.skip(kind) {
                break
            }
        }
        self.texts = texts
        self.flags = flags
    }

    private struct Reader {
        static let flag: UInt32 = 7
        static let text: UInt32 = 8
        static let list: UInt32 = 9
        /// Bytes of each kind of number.
        static let sizes: [UInt32: UInt64] = [
            0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8,
        ]

        private var rest: Data

        init(_ data: Data) { rest = data }

        mutating func bytes(_ count: UInt64) -> Data? {
            guard count <= UInt64(rest.count) else { return nil }
            defer { rest = rest.dropFirst(Int(count)) }
            return rest.prefix(Int(count))
        }

        mutating func number<Number: FixedWidthInteger>(_: Number.Type) -> Number? {
            bytes(UInt64(MemoryLayout<Number>.size))?.reversed().reduce(0) { $0 << 8 | Number($1) }
        }

        mutating func text() -> String? {
            number(UInt64.self).flatMap { bytes($0) }.map { String(decoding: $0, as: UTF8.self) }
        }

        /// False if it does not end within the data.
        mutating func skip(_ kind: UInt32) -> Bool {
            if let size = Self.sizes[kind] { return bytes(size) != nil }
            guard kind == Self.list, let inner = number(UInt32.self), let count = number(UInt64.self) else {
                return false
            }
            if let size = Self.sizes[inner] {
                let (all, isTooLong) = size.multipliedReportingOverflow(by: count)
                return !isTooLong && bytes(all) != nil
            }
            guard inner == Self.text, count <= UInt64(rest.count) else { return false }
            for _ in 0..<count where text() == nil { return false }
            return true
        }
    }
}
