/// A key or token. Prints as `<secret>` everywhere and cannot be encoded, so it stays out of settings and logs.
public struct Secret: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let value: String

    public init(_ value: String) {
        self.value = value
    }

    /// The real value, only for the request that needs it.
    public func reveal() -> String { value }

    public var description: String { "<secret>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Which secret; the raw value is its account name in the Keychain.
public enum SecretName: String, Sendable, CaseIterable {
    /// The decision model, reached directly.
    case typeSafe
    case openRouter
    /// Any other OpenAI-compatible address.
    case customAPI
    case elevenLabs
}

/// Keeps secrets.
public protocol SecretStore: Sendable {
    /// Nil if there is none.
    func secret(_ name: SecretName) throws -> Secret?
    /// Replaces an existing one.
    func save(_ secret: Secret, as name: SecretName) throws
    /// Does nothing if there is none.
    func remove(_ name: SecretName) throws
}
