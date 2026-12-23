import Core
import Foundation

/// One line of the conversation as the user sees it.
public struct Entry: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let role: Message.Role
    /// Grows while an answer streams in.
    public var text: String

    public init(id: UUID = UUID(), role: Message.Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

/// Everything the UI shows, at one moment.
public struct SessionSnapshot: Sendable, Equatable {
    public var state: AppState
    public var switches: Switches
    /// Set in the error state.
    public var problem: Problem?
    public var entries: [Entry]
    /// Set while Gallium waits for a yes or no.
    public var confirmation: Confirmation?
    /// Set while Gallium waits for an answer to its question; the next request answers it.
    public var question: String?
    /// Sum over the session.
    public var usage: Usage

    public init(
        state: AppState = .idle, switches: Switches = Switches(), problem: Problem? = nil, entries: [Entry] = [],
        confirmation: Confirmation? = nil, question: String? = nil, usage: Usage = Usage()
    ) {
        self.state = state
        self.switches = switches
        self.problem = problem
        self.entries = entries
        self.confirmation = confirmation
        self.question = question
        self.usage = usage
    }
}

public enum SessionCommand: Sendable, Equatable {
    /// A typed request; works with the mic off too.
    case submit(String)
    case micOff(Bool)
    case voiceOff(Bool)
    /// Yes or no to the confirmation with this id.
    case confirm(UUID, Bool)
    /// Continue after the user took over the mouse.
    case resume
    /// The emergency brake: stops task and voice at once.
    case stop
    /// Forget the context and start a new conversation.
    case startOver
}

/// Owns the conversation and the single app state.
public protocol SessionController: Sendable {
    /// The current snapshot first, then every change. Each caller gets its own stream.
    func snapshots() -> AsyncStream<SessionSnapshot>
    func send(_ command: SessionCommand) async
}
