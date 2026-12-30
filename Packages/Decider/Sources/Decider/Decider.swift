import Core

/// An answer with how sure the decision model is, from 0 to 1.
public struct Judgement<Answer: Sendable>: Sendable {
    public let answer: Answer
    public let confidence: Double

    public init(_ answer: Answer, confidence: Double) {
        self.answer = answer
        self.confidence = confidence
    }
}

extension Judgement: Equatable where Answer: Equatable {}

public enum RequestKind: String, Sendable, CaseIterable {
    /// Wants an answer.
    case chat
    /// Wants something done.
    case task
}

/// The fast decision model. Every question throws a `Problem` when the model is missing, slow or failing;
/// the caller then falls back to the main model, and for risk to asking the user.
public protocol DecisionModel: Sendable {
    /// Opens the connection, so that the next question is fast. Call it when speech starts, without waiting for it.
    func prepare() async
    /// Every judgement about a request in one question, and what follows from them. A missing, slow or failing model
    /// gives a careful decision instead of a problem; only cancelling throws.
    func decide(_ request: DecisionRequest) async throws(CancellationError) -> Decision
    /// Reads the screen that the next request will probably be about. Call it as soon as it is known.
    func prepare(for screen: ScreenView) async
    /// The step that a sentence which may not be over begins with, from fixed phrases alone. Nobody has judged whether
    /// it is meant for Gallium: ask `decide` about its words.
    func firstStep(of text: String) async -> FirstStep?
    /// Is this meant for Gallium? `context` holds the latest messages.
    func isAddressed(_ text: String, context: [Message]) async throws -> Judgement<Bool>
    /// Chat or task?
    func kind(of request: String, context: [Message]) async throws -> Judgement<RequestKind>
    /// The one action that fulfils the request, or nil if it needs the main model.
    func directAction(for request: String, on screen: ScreenView) async throws -> Judgement<ToolCall?>
    /// Where is the described target? Nil if it is not on the screen.
    func locate(_ target: String, on screen: ScreenView) async throws -> Judgement<ScreenTarget?>
    /// Did the action work?
    func didWork(_ call: ToolCall, before: ScreenView, after: ScreenView) async throws -> Judgement<Bool>
    /// Did the action do what the user asked for with `request`?
    func didWork(_ call: ToolCall, for request: String, before: ScreenView, after: ScreenView) async throws
        -> Judgement<Bool>
    /// Is the action irreversible, and of which kind? Nil means harmless.
    func risk(of call: ToolCall, on screen: ScreenView) async throws -> Judgement<Confirmation.Kind?>
    /// Did the user clearly order this step and its consequence with `request`?
    func isOrdered(_ call: ToolCall, _ kind: Confirmation.Kind, by request: String, on screen: ScreenView) async throws
        -> Judgement<Bool>
}

extension DecisionModel {
    /// Without a judgement nothing counts as ordered.
    public func isOrdered(
        _ call: ToolCall, _ kind: Confirmation.Kind, by request: String, on screen: ScreenView
    ) async throws -> Judgement<Bool> {
        Judgement(false, confidence: 0)
    }

    public func prepare() async {}

    public func prepare(for screen: ScreenView) async {}

    public func firstStep(of text: String) async -> FirstStep? { nil }

    public func decide(_ request: DecisionRequest) async throws(CancellationError) -> Decision {
        .undecided(request.origin)
    }

    public func didWork(
        _ call: ToolCall, for request: String, before: ScreenView, after: ScreenView
    ) async throws -> Judgement<Bool> {
        try await didWork(call, before: before, after: after)
    }
}
