import Core
import Models
import Store

/// What setting up needs from the implementations. `App` connects it.
public protocol SetupServices: Sendable {
    /// Whether an installed agent can be used; nil for a provider that is not an agent.
    func status(of provider: ModelProvider) async -> AgentStatus?
    /// Checks key and address of an API without starting a conversation. `newKey` is not saved yet; nil uses the saved
    /// one. Returns who pays. Throws a `Problem` or an `AddressProblem`.
    func check(_ choice: ModelChoice, newKey: Secret?) async throws -> Billing
    /// What goes into the Keychain for a checked key of an API: the key bound to the address of `choice`, so that it can
    /// never be sent to another one.
    func storedForm(of key: Secret, for choice: ModelChoice) throws -> Secret
    /// Models the provider offers; empty if it has no list.
    func models(for choice: ModelChoice) async throws -> [String]
    /// Checks an ElevenLabs key that is not saved yet. Throws a `Problem`.
    func checkVoiceKey(_ key: Secret) async throws
}

/// Services for tests and previews.
public struct FakeSetupServices: SetupServices {
    public var statuses: [String: AgentStatus]
    public var problem: Problem?
    public var addressProblem: AddressProblem?
    public var names: [String]

    public init(
        statuses: [String: AgentStatus] = [:], problem: Problem? = nil, addressProblem: AddressProblem? = nil,
        names: [String] = []
    ) {
        self.statuses = statuses
        self.problem = problem
        self.addressProblem = addressProblem
        self.names = names
    }

    public func status(of provider: ModelProvider) async -> AgentStatus? {
        provider.isAgent ? statuses[provider.id] ?? .notInstalled : nil
    }

    public func check(_ choice: ModelChoice, newKey: Secret?) async throws -> Billing {
        if let addressProblem { throw addressProblem }
        if let problem { throw problem }
        return .metered
    }

    public func storedForm(of key: Secret, for choice: ModelChoice) throws -> Secret {
        Secret("\(key.reveal()) for \(choice.address?.absoluteString ?? choice.provider)")
    }

    public func models(for choice: ModelChoice) async throws -> [String] { names }

    public func checkVoiceKey(_ key: Secret) async throws {
        if let problem { throw problem }
    }
}
