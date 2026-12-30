import Foundation
import Synchronization

/// A value and everyone who follows it.
final class Broadcast<Value: Sendable & Equatable>: Sendable {
    private struct State {
        var value: Value
        var observers: [UUID: AsyncStream<Value>.Continuation] = [:]
    }

    private let state: Mutex<State>
    private let keepsOnlyLatest: Bool

    init(_ value: Value, keepsOnlyLatest: Bool = false) {
        state = Mutex(State(value: value))
        self.keepsOnlyLatest = keepsOnlyLatest
    }

    var value: Value { state.withLock { $0.value } }

    func send(_ value: Value) {
        state.withLock { state in
            guard state.value != value else { return }
            state.value = value
            for observer in state.observers.values { observer.yield(value) }
        }
    }

    func stream() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream<Value>.makeStream(
            bufferingPolicy: keepsOnlyLatest ? .bufferingNewest(1) : .unbounded)
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.observers.removeValue(forKey: id) }
        }
        state.withLock { state in
            continuation.yield(state.value)
            state.observers[id] = continuation
        }
        return stream
    }
}
