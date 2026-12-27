import Core
import Decider

/// Every threshold, waiting time and limit of the decision model, and the order in which they apply.
/// The numbers belong to one model version (docs/adr/0003-decision-model.md); measure again before changing it.
struct DecisionRules: Sendable {
    /// Pinned, never an alias.
    var model = "typesafe/jev-1.16"

    // Thresholds, as probabilities from 0 to 1.
    var otherAssistantAbove = 0.5
    var addressedFrom = 0.3
    var taskFrom = 0.5
    var riskyAbove = 0.2
    /// For a single step. The rules in code know the usual words, and a mere suspicion must not ask the user.
    var riskyStepAbove = 0.5
    var simpleFrom = 0.7
    var actionFrom = 0.8
    var targetFrom = 0.8
    var workedFrom = 0.7
    var orderedFrom = 0.8
    /// For a step of the local model. It is wrong more often in German.
    var agreedFrom = 0.8
    var agreedInGermanFrom = 0.9

    // Waiting times, from the moment the request is sent.
    /// Then the same request goes out a second time and the first answer counts.
    var repeatAfter = Duration.milliseconds(500)
    var giveUpAfter = Duration.milliseconds(1200)

    /// How much longer than the judgement a step of the local model may take. Then the main model does it.
    var waitForStep = Duration.milliseconds(500)

    // Limits; long lists make the model slower and less exact.
    var maxControls = 60
    var maxApps = 80
    var maxTexts = 40
    var maxLabelLength = 120

    /// The first rule that matches wins.
    func route(_ answers: RequestAnswers, origin: RequestOrigin, options: RequestOptions) -> Decision.Route {
        if !origin.isExplicit, !isAddressed(answers).answer { return .ignore }
        if answers.task < taskFrom { return .chat }
        let action = directAction(answers, options: options).answer
        if answers.risky > riskyAbove { return .askFirst(action) }
        return action.map { .act($0) } ?? .mainModel
    }

    func judgements(_ answers: RequestAnswers, options: RequestOptions) -> Judgements {
        Judgements(
            isAddressed: isAddressed(answers), kind: kind(answers),
            directAction: directAction(answers, options: options),
            isRisky: Judgement(answers.risky, atLeast: riskyAbove.nextUp))
    }

    func isAddressed(_ answers: RequestAnswers) -> Judgement<Bool> {
        if answers.otherAssistant > otherAssistantAbove { return Judgement(false, confidence: answers.otherAssistant) }
        return Judgement(answers.addressed, atLeast: addressedFrom)
    }

    func kind(_ answers: RequestAnswers) -> Judgement<RequestKind> {
        let task = Judgement(answers.task, atLeast: taskFrom)
        return Judgement(task.answer ? .task : .chat, confidence: task.confidence)
    }

    func directAction(_ answers: RequestAnswers, options: RequestOptions) -> Judgement<ToolCall?> {
        guard answers.simple >= simpleFrom else { return Judgement(nil, confidence: 1 - answers.simple) }
        guard answers.action.probability >= actionFrom, let action = RequestAction(rawValue: answers.action.option)
        else { return Judgement(nil, confidence: 1 - answers.action.probability) }

        let call: ToolCall?
        var sureness = min(answers.simple, answers.action.probability)
        switch action {
        case .scrollDown: call = .scroll(.down, at: nil)
        case .scrollUp: call = .scroll(.up, at: nil)
        case .other: call = nil
        case .openApp:
            call = sure(answers.app).flatMap { options.apps[$0] }.map { .openApp($0.bundleIdentifier) }
            sureness = min(sureness, answers.app?.probability ?? 0)
        case .click:
            call = sure(answers.target).flatMap { options.controls[$0] }.map { .click(.element($0.id), .single) }
            sureness = min(sureness, answers.target?.probability ?? 0)
        }
        return Judgement(call, confidence: call == nil && action != .other ? 1 - sureness : sureness)
    }

    /// Whether the model is sure that the request means something else than this call.
    func contradicts(_ call: ToolCall, _ answers: RequestAnswers, options: RequestOptions) -> Bool {
        guard answers.action.probability >= actionFrom else { return false }
        // It does not get to know the names of fields, so it cannot tell one from another.
        func isOther(than id: String) -> Bool {
            guard let target = sure(answers.target), target != id else { return false }
            return options.controls[target]?.isField != true || options.controls[id]?.isField == false
        }
        switch (RequestAction(rawValue: answers.action.option), call) {
        case (.openApp, _): return sure(answers.app) != nil
        case (.click, .click(.element(let id), _)), (.click, .type(_, into: .element(let id)?)):
            return isOther(than: id)
        case (.click, _): return sure(answers.target) != nil
        case (.scrollDown, .scroll(.down, _)), (.scrollUp, .scroll(.up, _)): return false
        case (.scrollDown, _), (.scrollUp, _): return true
        case (.other, _), (nil, _): return false
        }
    }

    /// The chosen option, if it is likely enough.
    func sure(_ choice: Choice?) -> String? {
        guard let choice, choice.probability >= targetFrom else { return nil }
        return choice.option
    }
}

extension Judgement where Answer == Bool {
    /// Turns the probability of yes into an answer.
    init(_ probability: Double, atLeast threshold: Double) {
        let isYes = probability >= threshold
        self.init(isYes, confidence: isYes ? probability : 1 - probability)
    }
}
