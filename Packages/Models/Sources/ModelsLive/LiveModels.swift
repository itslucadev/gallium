import Core
import Foundation
import Models

/// Everything behind the user's choice of the main model. The app keeps one.
public final class LiveModels: Sendable {
    private let agents: [String: LiveAgent]
    private let key: @Sendable (ModelProvider) throws -> String?

    /// `key` reads the stored key of `ModelProvider.openRouter` or `.custom`; nil if there is none.
    public init(key: @escaping @Sendable (ModelProvider) throws -> String?) {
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

    /// The API for a choice. With `newKey` it uses that key instead of the stored one, to check it before saving.
    public func api(for choice: ModelChoice, newKey: String? = nil) throws -> ChatAPI {
        let stored = key
        switch choice.provider {
        case ModelProvider.openRouter.id:
            return .openRouter(model: choice.model) { try newKey ?? stored(.openRouter) }
        case ModelProvider.custom.id:
            let address = try APIAddress(choice.address?.absoluteString ?? "")
            return .custom(address, model: choice.model) { try newKey ?? stored(.custom) }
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
