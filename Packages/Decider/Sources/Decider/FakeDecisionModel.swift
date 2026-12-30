import Core

/// Decision model for tests: gives the prepared answers, and fails like a missing model where there is none.
public struct FakeDecisionModel: DecisionModel {
    /// Without one, `decide` answers as if the model were missing.
    public var decision: Decision?
    public var addressed: Judgement<Bool>?
    public var kind: Judgement<RequestKind>?
    public var directAction: Judgement<ToolCall?>?
    public var location: Judgement<ScreenTarget?>?
    public var worked: Judgement<Bool>?
    public var risk: Judgement<Confirmation.Kind?>?
    public var problem = Problem.unavailable(service: "fake")

    public init() {}

    public func decide(_ request: DecisionRequest) async throws(CancellationError) -> Decision {
        decision ?? .undecided(request.origin)
    }

    public func isAddressed(_ text: String, context: [Message]) async throws -> Judgement<Bool> {
        try prepared(addressed)
    }

    public func kind(of request: String, context: [Message]) async throws -> Judgement<RequestKind> {
        try prepared(kind)
    }

    public func directAction(for request: String, on screen: ScreenView) async throws -> Judgement<ToolCall?> {
        try prepared(directAction)
    }

    public func locate(_ target: String, on screen: ScreenView) async throws -> Judgement<ScreenTarget?> {
        try prepared(location)
    }

    public func didWork(_ call: ToolCall, before: ScreenView, after: ScreenView) async throws -> Judgement<Bool> {
        try prepared(worked)
    }

    public func risk(of call: ToolCall, on screen: ScreenView) async throws -> Judgement<Confirmation.Kind?> {
        try prepared(risk)
    }

    private func prepared<Answer>(_ judgement: Judgement<Answer>?) throws -> Judgement<Answer> {
        guard let judgement else { throw problem }
        return judgement
    }
}
