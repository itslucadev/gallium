import Core
import Synchronization

/// Agent for tests: runs the prepared tool calls through the toolbox, then answers.
public struct FakeInstalledAgent: InstalledAgent {
    public var calls: [ToolCall]
    public var answer: String
    public var ready: Bool

    public init(calls: [ToolCall] = [], answer: String, ready: Bool = true) {
        self.calls = calls
        self.answer = answer
        self.ready = ready
    }

    public func isReady() async -> Bool { ready }

    public func run(_ turn: Turn, tools: any Toolbox) -> AsyncThrowingStream<AgentEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                for call in calls where !Task.isCancelled { _ = await tools.run(call) }
                continuation.yield(.text(answer))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Model for tests: gives one prepared reply per call, then empty ones.
public final class FakeModelAPI: ModelAPI {
    private struct State {
        var replies: [[ModelEvent]]
        var turns: [Turn] = []
    }

    private let state: Mutex<State>
    private let problem: Problem?

    /// With a problem, every reply ends in it after the prepared events.
    public init(replies: [[ModelEvent]], problem: Problem? = nil) {
        state = Mutex(State(replies: replies))
        self.problem = problem
    }

    /// Every turn received so far.
    public var turns: [Turn] { state.withLock { $0.turns } }

    public func check() async throws {
        if let problem { throw problem }
    }

    public func reply(to turn: Turn, tools: [ToolDefinition]) -> AsyncThrowingStream<ModelEvent, any Error> {
        let events = state.withLock { state in
            state.turns.append(turn)
            return state.replies.isEmpty ? [] : state.replies.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: problem)
        }
    }
}
