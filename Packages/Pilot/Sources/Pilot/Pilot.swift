import Core
import Models

public enum PilotEvent: Sendable, Equatable {
    /// The next piece of the answer.
    case text(String)
    /// An action ran, or was refused.
    case acted(ToolCall, ToolResult)
    /// The user moved the mouse; the task waits.
    case paused
    case resumed
    case usage(Usage)
}

/// Runs tasks as a loop of look, decide, act and verify.
public protocol TaskPilot: Sendable {
    /// The Gallium tools with the safety gate inside, also for single direct actions.
    var tools: any Toolbox { get }
    /// Runs until the task is finished; throws a `Problem`. Cancelling the consumer stops everything at once.
    func run(_ turn: Turn, on route: ModelRoute) -> AsyncThrowingStream<PilotEvent, any Error>
}
