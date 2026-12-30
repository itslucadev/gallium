import Core
import Synchronization

/// A model for tests and previews: answers as prepared, and downloads only as far as told.
public final class FakeLocalModel: StepModel, LocalModelControl {
    private struct State {
        var answers: [String: StepAnswer]
        var lists: [[String]] = []
        var isOn = false
        var needs = 0
        var state: LocalModelState
        var observers: [AsyncStream<LocalModelState>.Continuation] = []
    }

    private let state: Mutex<State>

    public init(_ answers: [String: StepAnswer] = [:], state: LocalModelState = .absent) {
        self.state = Mutex(State(answers: answers, state: state))
    }

    public var isOn: Bool { state.withLock { $0.isOn } }
    /// The lists it was told to read in advance.
    public var lists: [[String]] { state.withLock { $0.lists } }

    public var needs: Int { state.withLock { $0.needs } }

    public func show(_ new: LocalModelState) {
        let observers = state.withLock { state in
            state.state = new
            return state.observers
        }
        for observer in observers { observer.yield(new) }
    }

    public func read(_ list: [String]) async { state.withLock { $0.lists.append(list) } }
    public func answer(_ request: String, on list: [String]) async -> StepAnswer? {
        state.withLock { $0.answers[request] }
    }

    public func wasNeeded() async { state.withLock { $0.needs += 1 } }

    public func states() async -> AsyncStream<LocalModelState> {
        let (stream, continuation) = AsyncStream<LocalModelState>.makeStream()
        state.withLock { state in
            continuation.yield(state.state)
            state.observers.append(continuation)
        }
        return stream
    }
    public func setOn(_ isOn: Bool) async { state.withLock { $0.isOn = isOn } }
    public func remove() async {
        await setOn(false)
        show(.absent)
    }
    public func stop() async { await setOn(false) }
}
