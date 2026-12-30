import Foundation

/// One entry of a conversation as models see it.
public struct Message: Sendable, Equatable {
    public enum Role: String, Sendable { case user, assistant }

    public enum Part: Sendable, Equatable {
        case text(String)
        case image(ScreenImage)
        case toolRequest(ToolRequest)
        /// Result for the tool request with this id.
        case toolResult(id: String, ToolResult)
    }

    public let role: Role
    public let parts: [Part]
    /// For messages of the user: whether these are the user's own words. Models do not get to know it.
    public let trust: Trust

    public init(_ role: Role, _ parts: [Part], trust: Trust = .trusted) {
        self.role = role
        self.parts = parts
        self.trust = trust
    }

    public init(_ role: Role, _ text: String) {
        self.init(role, [.text(text)])
    }
}

/// What a request used, summed up for the rough session cost.
public struct Usage: Sendable, Equatable {
    public var inputTokens: Int
    public var outputTokens: Int
    /// Nil when the provider does not say and the price is unknown.
    public var costInUSD: Decimal?

    public init(inputTokens: Int = 0, outputTokens: Int = 0, costInUSD: Decimal? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.costInUSD = costInUSD
    }
}
