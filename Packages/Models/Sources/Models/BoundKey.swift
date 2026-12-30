import Foundation

/// Scheme, host and port of an address: what a key belongs to.
public struct APIOrigin: Sendable, Hashable, Codable, CustomStringConvertible {
    /// For example `https://api.example.com:443`.
    public let description: String

    /// Nil if the address has no scheme or host.
    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased(), !host.isEmpty,
            let port = url.port ?? ["https": 443, "http": 80][scheme]
        else { return nil }
        description = "\(scheme)://\(host):\(port)"
    }
}

/// A key together with the only origin it may be sent to. Keep `stored` in the Keychain as one value, so that key and
/// origin cannot get separated. Prints as `<secret>`.
public struct BoundKey: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private struct Stored: Codable {
        let key: String
        let origin: APIOrigin
    }

    public let origin: APIOrigin
    private let key: String

    public init(_ key: String, for origin: APIOrigin) {
        self.key = key
        self.origin = origin
    }

    /// Nil for anything that was not made by `stored`, for example a bare key: its origin is unknown.
    public init?(stored: String) {
        guard let value = try? JSONDecoder().decode(Stored.self, from: Data(stored.utf8)) else { return nil }
        self.init(value.key, for: value.origin)
    }

    /// Key and origin in one text, for the Keychain only.
    public var stored: String {
        let value = try? JSONEncoder().encode(Stored(key: key, origin: origin))
        return String(decoding: value ?? Data(), as: UTF8.self)
    }

    /// The key, but only for its own origin.
    public func reveal(for origin: APIOrigin) -> String? { origin == self.origin ? key : nil }

    public var description: String { "<secret>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}
