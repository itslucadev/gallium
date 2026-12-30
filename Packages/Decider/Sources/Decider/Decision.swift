import Core

/// Where a request came from. Decides whether Gallium must first find out if it was meant at all.
public enum RequestOrigin: String, Sendable, CaseIterable {
    /// Always-on listening.
    case speech
    /// Speech while Gallium waits for an answer to its own question.
    case reply
    /// Speech after the talk hotkey.
    case hotkey
    case typed

    /// The user turned to Gallium on purpose, so the request is never ignored.
    public var isExplicit: Bool { self == .hotkey || self == .typed }
}

/// Everything the decision model may know about one request.
public struct DecisionRequest: Sendable, Equatable {
    public let text: String
    public let origin: RequestOrigin
    /// What Gallium said just before; nil if no conversation is running.
    public let lastAnswer: String?
    /// The front window, best read while the user still speaks. Without it no click can be decided.
    public let screen: ScreenView?

    public init(_ text: String, origin: RequestOrigin, lastAnswer: String? = nil, screen: ScreenView? = nil) {
        self.text = text
        self.origin = origin
        self.lastAnswer = lastAnswer
        self.screen = screen
    }
}

/// All judgements about one request, from a single question to the decision model.
public struct Judgements: Sendable, Equatable {
    public let isAddressed: Judgement<Bool>
    public let kind: Judgement<RequestKind>
    /// Nil if the request needs the main model.
    public let directAction: Judgement<ToolCall?>
    public let isRisky: Judgement<Bool>

    public init(
        isAddressed: Judgement<Bool>, kind: Judgement<RequestKind>, directAction: Judgement<ToolCall?>,
        isRisky: Judgement<Bool>
    ) {
        self.isAddressed = isAddressed
        self.kind = kind
        self.directAction = directAction
        self.isRisky = isRisky
    }
}

/// Why the decision model could not judge anything, where the user can do something about it or has to wait.
public enum DecisionGap: Sendable, Equatable {
    case noKey
    /// No network, or the service is down or too slow.
    case unreachable
}

/// What to do with a request. There is always one, also without the decision model.
public struct Decision: Sendable, Equatable {
    public enum Route: Sendable, Equatable {
        /// Not meant for Gallium.
        case ignore
        /// Wants an answer; the main model gives it.
        case chat
        /// This one action does it. It still goes through the toolbox and its safety gate.
        case act(ToolCall)
        /// Risky, or nobody could judge the risk: get a yes before this action. Without an action the main model
        /// works out the steps, and must not take the risk without a yes either.
        case askFirst(ToolCall?)
        /// A task for the main model.
        case mainModel
    }

    public enum Source: String, Sendable {
        case model
        /// A fixed phrase named the action, because the model did not answer or was unsure about the step.
        case phrases
        /// The local model named the action. The decision model judged addressee, task and risk, and agreed to it.
        case localModel
        /// Neither the model nor a phrase decided.
        case none
    }

    public let route: Route
    public let source: Source
    /// Nil if the model did not answer. Then the risk is unknown, not low.
    public let judgements: Judgements?
    /// To be told to the user, set only once per session: the key is rejected or its credit used up.
    public let notice: Problem?
    public let usage: Usage?
    /// Set in every decision without the model, except when its key is rejected or used up: `notice` tells that.
    public let gap: DecisionGap?

    public init(
        _ route: Route, source: Source, judgements: Judgements? = nil, notice: Problem? = nil, usage: Usage? = nil,
        gap: DecisionGap? = nil
    ) {
        self.route = route
        self.source = source
        self.judgements = judgements
        self.notice = notice
        self.usage = usage
        self.gap = gap
    }

    /// The decision when nobody can judge: requests made on purpose go to the main model, other speech is ignored.
    public static func undecided(
        _ origin: RequestOrigin, notice: Problem? = nil, gap: DecisionGap? = nil
    ) -> Decision {
        Decision(origin == .speech ? .ignore : .mainModel, source: .none, notice: notice, gap: gap)
    }
}

extension Verdict {
    /// Adds the model's risk judgement to the verdict of the offline rules. The result is never looser than either.
    /// Pass nil if the model gave no answer; unknown risk needs a yes.
    public func tightened(by risk: Judgement<Confirmation.Kind?>?, target: String, app: String?) -> Verdict {
        guard case .allow = self else { return self }
        guard let risk else { return .confirm(Confirmation(kind: .other, target: target, app: app)) }
        guard let kind = risk.answer else { return .allow }
        return .confirm(Confirmation(kind: kind, target: target, app: app))
    }
}
