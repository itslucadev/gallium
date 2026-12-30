import Foundation
import Synchronization

/// Session for tests and previews: shows what it is given and records commands.
public final class FakeSessionController: SessionController {
    private struct State {
        var snapshot: SessionSnapshot
        var commands: [SessionCommand] = []
        var observers: [UUID: AsyncStream<SessionSnapshot>.Continuation] = [:]
    }

    private let state: Mutex<State>

    public init(snapshot: SessionSnapshot = SessionSnapshot()) {
        state = Mutex(State(snapshot: snapshot))
    }

    public var commands: [SessionCommand] { state.withLock { $0.commands } }

    public func show(_ snapshot: SessionSnapshot) {
        let observers = state.withLock { state in
            state.snapshot = snapshot
            return Array(state.observers.values)
        }
        // Outside the lock: waking an observer that is being cancelled waits for its `onTermination`, which needs it.
        for observer in observers { observer.yield(snapshot) }
    }

    public func snapshots() -> AsyncStream<SessionSnapshot> {
        let (stream, continuation) = AsyncStream<SessionSnapshot>.makeStream()
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.observers.removeValue(forKey: id) }
        }
        state.withLock { state in
            continuation.yield(state.snapshot)
            state.observers[id] = continuation
        }
        return stream
    }

    public func send(_ command: SessionCommand) async {
        state.withLock { $0.commands.append(command) }
    }
}
