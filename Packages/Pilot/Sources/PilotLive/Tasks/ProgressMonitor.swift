import Core
import Pilot

/// Notices when a task goes in circles, and whether its last step was ever checked.
struct ProgressMonitor {
    private static let maxWithoutEffect = 6
    /// What the same action on the same looking screen may cost: it is over with the fourth time. Again and again in a
    /// row and with an effect it may be a "+" that has to be clicked often, so that is cheaper.
    private static let maxCost = 10
    private static let cost = (usual: 3, inARow: 1)
    private static let maxLooks = 6
    private static let maxSteps = 150

    private var steps = 0
    private var withoutEffect = 0
    private var looksInARow = 0
    private var seen: [String: Int] = [:]
    private(set) var isStuck = false
    /// The last action had no visible effect or failed, and nothing after it shows that the goal was reached.
    private(set) var needsCheck = false
    private(set) var actions = 0
    private var lastEffect: Outcome.Effect?
    private var lastAction: ToolCall?
    /// In a few words, for a task that is continued later.
    private(set) var log: [String] = []

    mutating func record(_ call: ToolCall, _ effect: Outcome.Effect, before: ScreenState?) {
        steps += 1
        switch call {
        case .look:
            looksInARow += 1
            if effect == .none { needsCheck = false }
        case .ask: looksInARow = 0
        case .plan: break
        default:
            looksInARow = 0
            actions += 1
            lastEffect = effect
            withoutEffect = effect == .changed || effect == .none ? 0 : withoutEffect + 1
            needsCheck = effect == .unchanged || effect == .failed
            seen["\(call)|\(Self.key(before))", default: 0] +=
                effect == .changed && call == lastAction ? Self.cost.inARow : Self.cost.usual
            lastAction = call
            log = Array((log + ["\(call.summary): \(effect)"]).suffix(20))
        }
        isStuck =
            isStuck || withoutEffect >= Self.maxWithoutEffect || looksInARow >= Self.maxLooks
            || steps >= Self.maxSteps || seen.values.contains { $0 >= Self.maxCost }
    }

    mutating func markChecked() { needsCheck = false }

    /// What is seen counts first. A claim of the model counts only if nothing was done after it.
    func end(claim: (goal: GoalClaim, actions: Int)?) -> TaskEnd {
        let goal = claim.flatMap { $0.actions == actions ? $0.goal : nil }
        switch lastEffect {
        case .refused: return .notReached(.refused)
        case .failed: return .notReached(.failed)
        case nil, .changed, .unchanged, .some(.none): break
        }
        if case .notReached(let reason) = goal { return .notReached(.gaveUp(reason)) }
        if lastEffect == nil { return .answered }
        return needsCheck || goal == nil ? .notReached(.unverified) : .reached
    }

    /// The same key for the same looking screen.
    private static func key(_ state: ScreenState?) -> Int {
        guard let state else { return 0 }
        var hasher = Hasher()
        hasher.combine(state.view.frontApp)
        hasher.combine(state.view.windowTitle)
        for element in state.view.elements {
            hasher.combine(element.role)
            hasher.combine(element.label)
            hasher.combine(Int(element.frame.minY))
        }
        for cell in state.imprint?.cells.dropFirst(Imprint.columns) ?? [] { hasher.combine(cell / 32) }
        return hasher.finalize()
    }
}

extension ToolCall {
    /// Without what was typed, which may be private and long.
    fileprivate var summary: String {
        switch self {
        case .look: "look"
        case .openApp(let app): "open_app \(app)"
        case .quitApp(let app): "quit_app \(app)"
        case .openURL(let url): "open_url \(url.host() ?? "")"
        case .click: "click"
        case .type: "type"
        case .press(let keys): "press \(keys)"
        case .scroll(let direction, _): "scroll \(direction.rawValue)"
        case .ask: "ask"
        case .plan: "plan"
        }
    }
}
