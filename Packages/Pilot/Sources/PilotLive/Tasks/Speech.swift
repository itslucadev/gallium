import Foundation
import Synchronization

/// What the model says about the goal. Never enough for success on its own.
enum GoalClaim: Sendable, Equatable {
    case reached
    case notReached(String)
}

/// Decides which part of the streamed answer the user gets. The mark at the end, `[goal reached: seen]`,
/// `[goal reached: told]` or `[goal not reached: reason]`, is taken out. After an action the text waits for it: if the
/// user sees the result anyway, words would only be in the way.
final class Speech: Sendable {
    private struct State {
        var pending = ""
        var claim: (goal: GoalClaim, actions: Int)?
        /// Said after an action, so it waits for the end.
        var held = ""
        /// The model says that the user sees everything.
        var isSeen = false

        mutating func pass(_ text: some StringProtocol, actions: Int) -> String {
            guard actions > 0 else { return String(text) }
            held += text
            return ""
        }
    }

    private static let start = "[goal"
    private static let maxLength = 400
    private let state = Mutex(State())

    /// The last claim and how many actions had run by then.
    var claim: (goal: GoalClaim, actions: Int)? { state.withLock { $0.claim } }

    /// The part of the text that can be shown already.
    func add(_ piece: String, actions: Int) -> String {
        state.withLock { state in
            state.pending += piece
            var visible = ""
            while let bracket = state.pending.firstIndex(of: "[") {
                let rest = state.pending[bracket...]
                let lowercased = rest.lowercased()
                if lowercased.hasPrefix(Self.start) {
                    if let end = rest.firstIndex(of: "]") {
                        if let goal = Self.read(rest[..<end]) {
                            state.claim = (goal, actions)
                            state.isSeen = rest[..<end].lowercased().hasSuffix("seen")
                            var before = state.pending[..<bracket]
                            while before.last?.isWhitespace == true { before.removeLast() }
                            let after = String(rest[rest.index(after: end)...])
                            visible += state.pass(before, actions: actions)
                            state.pending = after
                            continue
                        }
                    } else if rest.count <= Self.maxLength {
                        return visible
                    }
                } else if Self.start.hasPrefix(lowercased) {
                    return visible
                }
                let after = String(rest.dropFirst())
                visible += state.pass(state.pending[...bracket], actions: actions)
                state.pending = after
            }
            // Spaces before a mark disappear with it, so they wait for what comes next.
            let end = state.pending.lastIndex { !$0.isWhitespace }.map(state.pending.index(after:))
            let cut = end ?? state.pending.startIndex
            let after = String(state.pending[cut...])
            visible += state.pass(state.pending[..<cut], actions: actions)
            state.pending = after
            return visible
        }
    }

    /// What is left at the end. An unfinished mark is just text. Text is dropped only if the goal was reached and the
    /// user sees it, and a question never is.
    func finish(isReached: Bool) -> String {
        state.withLock { state in
            let rest = state.held + (state.pending.allSatisfy(\.isWhitespace) ? "" : state.pending)
            let isDropped = isReached && state.isSeen && !state.held.contains("?")
            (state.held, state.pending) = ("", "")
            return isDropped ? "" : rest
        }
    }

    private static func read(_ mark: Substring) -> GoalClaim? {
        let words = mark.dropFirst().split(separator: ":", maxSplits: 1)
        switch words.first?.lowercased().split(separator: " ").joined(separator: " ") {
        case "goal reached": return .reached
        case "goal not reached":
            return .notReached(ElementReader.clean(words.count > 1 ? String(words[1]) : "", limit: 300))
        default: return nil
        }
    }
}
