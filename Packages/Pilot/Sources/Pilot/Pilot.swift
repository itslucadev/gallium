import Core
import Foundation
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
    /// Somebody judged this risky. A single call asks the user first if it can have consequences. In a task, the risky
    /// step itself does, and every step of which nobody can say what it does; the way there stays free.
    case mustConfirm(Confirmation.Kind)
}

/// Judges actions that the main model chose, in addition to the rules in code. Nil means harmless.
/// It can only make a verdict stricter. If it throws or is slow, the user is asked.
public typealias RiskJudge = @Sendable (ToolCall, ScreenView) async throws -> Confirmation.Kind?

/// Whether the user clearly ordered this step, which has a consequence of this kind, with these words.
/// If it throws or is slow, the user is asked.
public typealias OrderJudge = @Sendable (ToolCall, ScreenView, Confirmation.Kind, String) async throws -> Bool

/// Runs tasks as a loop of look, decide, act and verify.
///
/// All work carries the `Trust` of whoever asked for it. With `untrusted` the user is asked before every risky step,
/// whatever the `ConfirmationMode` says. Whoever leaves it out gets `untrusted`.
public protocol TaskPilot: Sendable {
    /// The Gallium tools with the safety gate inside, for single direct actions.
    /// - Parameters:
    ///   - caution: A hint about risk, for a call that somebody judged already.
    ///   - request: The words that ordered the call.
    ///   - trust: Whether the user said them.
    ///   - clearance: Asked right before the call acts.
    func tools(_ caution: Caution, for request: String, trust: Trust, clearance: Clearance) -> any Toolbox
    /// Gets ready for `run` with the same conversation, instructions, route and model, so that it answers sooner.
    /// Call it early, without waiting for it. Failures show up in `run`.
    func prepare(conversation: UUID, instructions: String, on route: ModelRoute, model: String?) async
    /// Runs until the task is finished; throws a `Problem`, or a `CancellationError` after the emergency brake.
    /// Cancelling the consumer stops everything at once. A new turn of the same conversation continues where a
    /// stopped one was.
    /// - Parameters:
    ///   - trust: Holds for the whole task. An untrusted answer to a question of the task lowers it.
    ///   - clearance: Asked right before anything acts or asks. Looking and thinking go on meanwhile.
    ///   - onEnd: Told how the task ended right before the stream ends. Not called if the stream throws: then the error
    ///     is the result, `Problem.stuck` included. A pilot that cannot tell never calls it, which must not be taken for
    ///     success.
    func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, trust: Trust, clearance: Clearance,
        onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error>
    /// Goes on after `PilotEvent.paused`.
    func resume()
}

extension TaskPilot {
    public var tools: any Toolbox { tools(.standard) }

    public func tools(_ caution: Caution, trust: Trust = .untrusted) -> any Toolbox {
        tools(caution, for: "", trust: trust)
    }

    public func tools(_ caution: Caution, for request: String, trust: Trust) -> any Toolbox {
        tools(caution, for: request, trust: trust, clearance: .given)
    }

    public func prepare(conversation: UUID, instructions: String, on route: ModelRoute, model: String?) async {}

    public func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution = .standard, trust: Trust = .untrusted
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        run(turn, on: route, caution: caution, trust: trust) { _ in }
    }

    public func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, trust: Trust, onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        run(turn, on: route, caution: caution, trust: trust, clearance: .given, onEnd: onEnd)
    }
}
