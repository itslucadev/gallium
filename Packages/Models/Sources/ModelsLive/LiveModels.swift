import Core
import Foundation
import Models

/// Everything behind the user's choice of the main model. The app keeps one.
public final class LiveModels: Sendable {
    private let agents: [String: LiveAgent]
    private let key: @Sendable (ModelProvider, APIOrigin) throws -> BoundKey?

    /// `key` reads the stored key of `ModelProvider.openRouter` or `.custom` for an origin; nil if there is none. A key
    /// bound to another origin is not sent but reported as missing.
    public init(key: @escaping @Sendable (ModelProvider, APIOrigin) throws -> BoundKey?) {
        self.key = key
        agents = Dictionary(
            uniqueKeysWithValues: ModelProvider.all.compactMap { provider in
                LiveAgent(provider).map { (provider.id, $0) }
            })
    }

    /// The agent of a provider, for its status; nil for an API.
    public func agent(_ provider: ModelProvider) -> (any InstalledAgent)? { agents[provider.id] }

    /// The route for a choice. Its model is `choice.model`, which also belongs into every `Turn`. Throws an
    /// `AddressProblem`, or a `Problem` for a provider this version does not know.
    public func route(for choice: ModelChoice) throws -> ModelRoute {
        if let agent = agents[choice.provider] { return .agent(agent) }
        return .api(try api(for: choice))
    }

    /// The API for a choice. With `newKey` it uses that key instead of the stored one, to check it before
    /// saving. Save it as `BoundKey(newKey, for: api.origin).stored`.
    public func api(for choice: ModelChoice, newKey: String? = nil) throws -> ChatAPI {
        let stored = key
        switch choice.provider {
        case ModelProvider.openRouter.id:
            return .openRouter(model: choice.model) { origin in
                try newKey.map { BoundKey($0, for: origin) } ?? stored(.openRouter, origin)
            }
        case ModelProvider.custom.id:
            let address = try APIAddress(choice.address?.absoluteString ?? "")
            return .custom(address, model: choice.model) { origin in
                try newKey.map { BoundKey($0, for: origin) } ?? stored(.custom, origin)
            }
        default: throw Problem.unexpected(detail: "unknown provider")
        }
    }

    /// Ends every agent, for example when the user picks another provider or quits.
    public func stop() async {
        await withTaskGroup { group in
            for agent in agents.values { group.addTask { await agent.stop() } }
        }
    }
}
