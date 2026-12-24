import Core
import Models

public enum PilotEvent: Sendable, Equatable {
    /// The next piece of the answer.
    case text(String)
    /// An action ran or was refused, or the screen was looked at. A look that worked carries its screen.
    case acted(ToolCall, ToolResult)
    /// The user moved the mouse; the task waits.
    case paused
    case resumed
    case usage(Usage)
}

/// How a task ended. Decided by what was seen; what the model says can only make it worse.
public enum TaskEnd: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// Something was done, but nothing shows that it worked, or the model did not say that it did.
        case unverified
        /// The user or the safety gate refused the last action.
        case refused
        /// The last action did not work.
        case failed
        /// The model gave up. In its own words, so untrusted and possibly empty.
        case gaveUp(String)
    }

    /// A reply without any action.
    case answered
    /// The last action had an effect or was checked afterwards, and the model says that the goal is reached.
    case reached
    case notReached(Reason)
}

/// A hint about risk from whoever hands over the work. It can only make the safety gate stricter.
public enum Caution: Sendable, Equatable {
    /// The rules of the safety gate decide alone.
    case standard
    /// Somebody judged this risky. A single call always asks the user first. In a task, every action that can have
    /// consequences does; looking around, opening apps and filling in fields stay free.
    case mustConfirm(Confirmation.Kind)
}

/// Judges actions that the main model chose, in addition to the rules in code. Nil means harmless.
/// It can only make a verdict stricter. If it throws or is slow, the user is asked.
public typealias RiskJudge = @Sendable (ToolCall, ScreenView) async throws -> Confirmation.Kind?

/// Whether the user clearly ordered this step, which has a consequence of this kind, with these words.
/// If it throws or is slow, the user is asked.
public typealias OrderJudge = @Sendable (ToolCall, ScreenView, Confirmation.Kind, String) async throws -> Bool

/// Runs tasks as a loop of look, decide, act and verify.
public protocol TaskPilot: Sendable {
    /// The Gallium tools with the safety gate inside, also for single direct actions.
    var tools: any Toolbox { get }
    /// The same tools with a hint about risk, for a call that somebody judged already.
    func tools(_ caution: Caution) -> any Toolbox
    /// The same, for a call the user ordered with these words.
    func tools(_ caution: Caution, for request: String) -> any Toolbox
    /// Runs until the task is finished; throws a `Problem`, or a `CancellationError` after the emergency brake.
    /// Cancelling the consumer stops everything at once. A new turn of the same conversation continues where a
    /// stopped one was.
    func run(_ turn: Turn, on route: ModelRoute, caution: Caution) -> AsyncThrowingStream<PilotEvent, any Error>
    /// The same, and reports how the task ended right before the stream ends. Not called if the stream throws: then
    /// the error is the result, `Problem.stuck` included.
    func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error>
    /// Goes on after `PilotEvent.paused`.
    func resume()
}

extension TaskPilot {
    public func tools(_ caution: Caution, for request: String) -> any Toolbox { tools(caution) }

    public func run(_ turn: Turn, on route: ModelRoute) -> AsyncThrowingStream<PilotEvent, any Error> {
        run(turn, on: route, caution: .standard)
    }

    /// For pilots that cannot tell: `onEnd` is never called, which must not be taken for success.
    public func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        run(turn, on: route, caution: caution)
    }
}
