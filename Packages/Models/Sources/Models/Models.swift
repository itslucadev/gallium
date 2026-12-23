import Core
import Foundation

/// One request to the main model, the same for both routes.
public struct Turn: Sendable, Equatable {
    /// Same id, same conversation; an installed agent keeps its own context under it.
    public let conversation: UUID
    /// What Gallium is and how it should behave.
    public let instructions: String
    /// The whole conversation, newest last. An agent that knows the conversation needs only the last one.
    public let messages: [Message]
    /// The provider's name for the model; nil for its default.
    public let model: String?

    public init(conversation: UUID, instructions: String, messages: [Message], model: String? = nil) {
        self.conversation = conversation
        self.instructions = instructions
        self.messages = messages
        self.model = model
    }
}

public enum AgentEvent: Sendable, Equatable {
    /// The next piece of the answer.
    case text(String)
    case usage(Usage)
}

public enum ModelEvent: Sendable, Equatable {
    /// The next piece of the answer.
    case text(String)
    /// Sent as soon as the request is complete, never truncated.
    case toolRequest(ToolRequest)
    case usage(Usage)
}

/// An agent installed on this Mac, on the user's own sign-in. It runs its own loop.
public protocol InstalledAgent: Sendable {
    /// Whether the agent is installed and signed in.
    func isReady() async -> Bool
    /// Runs until the agent is finished. `tools` are the only tools it can use. Cancelling the consumer stops it.
    func run(_ turn: Turn, tools: any Toolbox) -> AsyncThrowingStream<AgentEvent, any Error>
}

/// A model behind an API key or a local server. Gallium runs the loop, so this is a single step of it.
public protocol ModelAPI: Sendable {
    /// Checks key and address without starting a conversation; throws a `Problem`.
    func check() async throws
    /// Streams one reply. Cancelling the consumer stops it.
    func reply(to turn: Turn, tools: [ToolDefinition]) -> AsyncThrowingStream<ModelEvent, any Error>
}

/// The two ways to the main model.
public enum ModelRoute: Sendable {
    case agent(any InstalledAgent)
    case api(any ModelAPI)
}
