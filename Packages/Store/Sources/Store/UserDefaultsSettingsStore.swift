import Foundation
import Synchronization

/// AppSettings as one JSON value in the user defaults.
public final class UserDefaultsSettingsStore: SettingsStore {
    private struct State {
        var settings: AppSettings
        var observers: [UUID: AsyncStream<AppSettings>.Continuation] = [:]
    }

    private static let key = "settings"
    private let suite: String?
    private let state: Mutex<State>
    private let updating = Mutex(())

    /// `suite` separates tests from the real settings; nil is the app's own domain.
    public init(suite: String? = nil) {
        self.suite = suite
        let saved = UserDefaults(suiteName: suite)?.data(forKey: Self.key)
        let settings = saved.flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        state = Mutex(State(settings: settings ?? AppSettings()))
    }

    public var current: AppSettings { state.withLock { $0.settings } }

    public func update(_ change: @Sendable (inout AppSettings) -> Void) {
        // One update at a time, so observers see the changes in order.
        updating.withLock { _ in
            let (settings, observers, hasChanged) = state.withLock { state in
                let old = state.settings
                change(&state.settings)
                return (state.settings, Array(state.observers.values), state.settings != old)
            }
            guard hasChanged else { return }
            if let data = try? JSONEncoder().encode(settings) {
                UserDefaults(suiteName: suite)?.set(data, forKey: Self.key)
            }
            // Outside the state lock: waking an observer that is being cancelled waits for its `onTermination`.
            for observer in observers { observer.yield(settings) }
        }
    }

    public func changes() -> AsyncStream<AppSettings> {
        let (stream, continuation) = AsyncStream<AppSettings>.makeStream()
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            self?.removeObserver(id)
        }
        state.withLock { state in
            continuation.yield(state.settings)
            state.observers[id] = continuation
        }
        return stream
    }

    private func removeObserver(_ id: UUID) {
        state.withLock { _ = $0.observers.removeValue(forKey: id) }
    }
}
