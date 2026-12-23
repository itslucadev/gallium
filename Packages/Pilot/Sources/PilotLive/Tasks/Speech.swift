import Foundation
import Synchronization

/// What the model says about the goal. Never enough for success on its own.
enum GoalClaim: Sendable, Equatable {
    case reached
    case notReached(String)
}

/// Takes the mark `[goal reached]` or `[goal not reached: reason]` out of the streamed answer.
final class Speech: Sendable {
    private struct State {
        var pending = ""
        var claim: (goal: GoalClaim, actions: Int)?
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
                if rest.lowercased().hasPrefix(Self.start) {
                    if let end = rest.firstIndex(of: "]") {
                        if let goal = Self.read(rest[..<end]) {
                            state.claim = (goal, actions)
                            visible += state.pending[..<bracket]
                            while visible.last?.isWhitespace == true { visible.removeLast() }
                            state.pending = String(rest[rest.index(after: end)...])
                            continue
                        }
                    } else if rest.count <= Self.maxLength {
                        return visible
                    }
                } else if Self.start.hasPrefix(rest.lowercased()) {
                    return visible
                }
                visible += state.pending[...bracket]
                state.pending = String(rest.dropFirst())
            }
            // Spaces before a mark disappear with it, so they wait for what comes next.
            let end = state.pending.lastIndex { !$0.isWhitespace }.map(state.pending.index(after:))
            visible += state.pending[..<(end ?? state.pending.startIndex)]
            state.pending = String(state.pending[(end ?? state.pending.startIndex)...])
            return visible
        }
    }

    /// An unfinished mark is just text.
    func finish() -> String {
        state.withLock { state in
            defer { state.pending = "" }
            return state.pending.allSatisfy(\.isWhitespace) ? "" : state.pending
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
