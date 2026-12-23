import Foundation
import Session
import Synchronization

/// The current snapshot and everyone who follows it.
final class Broadcast: Sendable {
    private struct State {
        var snapshot: SessionSnapshot
        var observers: [UUID: AsyncStream<SessionSnapshot>.Continuation] = [:]
    }

    private let state: Mutex<State>

    init(_ snapshot: SessionSnapshot) {
        state = Mutex(State(snapshot: snapshot))
    }

    var current: SessionSnapshot { state.withLock { $0.snapshot } }

    /// Only one caller at a time, or observers could see two changes in the wrong order.
    func send(_ snapshot: SessionSnapshot) {
        let observers = state.withLock { state -> [AsyncStream<SessionSnapshot>.Continuation] in
            guard state.snapshot != snapshot else { return [] }
            state.snapshot = snapshot
            return Array(state.observers.values)
        }
        // Outside the lock: waking an observer that is being cancelled waits for its `onTermination`, which needs it.
        for observer in observers { observer.yield(snapshot) }
    }

    func stream() -> AsyncStream<SessionSnapshot> {
        let (stream, continuation) = AsyncStream<SessionSnapshot>.makeStream()
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.observers.removeValue(forKey: id) }
        }
        state.withLock { state in
            continuation.yield(state.snapshot)
            state.observers[id] = continuation
        }
        return stream
    }
}
