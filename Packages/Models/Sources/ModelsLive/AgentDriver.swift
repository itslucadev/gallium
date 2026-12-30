import Core
import Foundation
import Models

/// What an agent is started with.
struct AgentSetup: Sendable {
    let instructions: String
    let model: String
    let folder: AgentFolder
    let desk: ToolDesk
    /// Only for agents that get the tools over MCP.
    let server: Server?

    struct Server: Sendable {
        let address: String
        let secret: SessionSecret
    }
}

/// How one kind of agent is started and spoken to. `AgentHost` does the rest: folder, tool server, time limits, ending.
protocol AgentDriver: Sendable {
    var provider: ModelProvider { get }
    var executableNames: [String] { get }
    var usesToolServer: Bool { get }
    /// Arguments of the command that tells whether the user is signed in.
    var statusArguments: [String] { get }
    func status(exitCode: Int32?, output: String) -> AgentStatus
    /// Arguments of the command that lists the models; empty if the agent has none and `models` knows them.
    var modelArguments: [String] { get }
    /// The names of the models to choose from.
    func models(output: String) -> [String]
    /// Arguments and environment; may write configuration files into the folder.
    func launch(_ setup: AgentSetup) throws -> (arguments: [String], environment: [String: String])
    /// Speaks to the fresh process until it is ready for a turn. Throws if it offers more than Gallium's tools.
    func connect(_ process: AgentProcess, _ setup: AgentSetup) async throws -> any AgentSession
}

/// A connected agent that holds one conversation.
protocol AgentSession: Sendable {
    /// Runs one turn. Has to call `ToolDesk.trust` once the agent is checked. Any error ends the agent.
    func run(_ prompt: AgentPrompt, emit: @escaping @Sendable (AgentEvent) -> Void) async throws
}

/// What an agent is told in one turn.
struct AgentPrompt: Sendable, Equatable {
    /// Includes what was said before, if the agent does not know it.
    let text: String
    let images: [ScreenImage]

    /// `known` is how many messages of the conversation the agent has already seen, its own answers included.
    init(_ messages: [Message], known: Int) {
        let newest = messages.last
        // Quoted, because an answer may repeat screen content that looks like a line of the user.
        let missed = messages.dropLast().dropFirst(known).compactMap { message -> String? in
            let text = Self.text(of: message)
            return text.isEmpty
                ? nil : "\(message.role == .user ? "User" : "You"): \(JSONValue.string(text).encodedText)"
        }
        let request = newest.map(Self.text) ?? ""
        text =
            missed.isEmpty
            ? request : "Earlier in this conversation:\n\(missed.joined(separator: "\n"))\n\nNow:\n\(request)"
        images = newest?.parts.compactMap { if case .image(let image) = $0 { image } else { nil } } ?? []
    }

    private static func text(of message: Message) -> String {
        message.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }
}

/// Puts the pieces of an answer together: separate messages of the agent stay separate paragraphs.
struct AnswerText {
    private var hasText = false
    private var startsParagraph = false

    mutating func beginMessage() { startsParagraph = hasText }

    mutating func piece(_ text: String) -> AgentEvent? {
        guard !text.isEmpty else { return nil }
        defer { (hasText, startsParagraph) = (true, false) }
        return .text(startsParagraph ? "\n\n" + text : text)
    }
}

extension Problem {
    /// The agent has or used something besides Gallium's tools.
    static func untrusted(_ provider: ModelProvider, _ detail: String) -> Problem {
        .unexpected(detail: "\(provider.name) stopped: \(detail)")
    }
}
