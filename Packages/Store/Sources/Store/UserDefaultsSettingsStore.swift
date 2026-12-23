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

    /// `suite` separates tests from the real settings; nil is the app's own domain.
    public init(suite: String? = nil) {
        self.suite = suite
        let saved = UserDefaults(suiteName: suite)?.data(forKey: Self.key)
        let settings = saved.flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        state = Mutex(State(settings: settings ?? AppSettings()))
    }

    public var current: AppSettings { state.withLock { $0.settings } }

    public func update(_ change: @Sendable (inout AppSettings) -> Void) {
        state.withLock { state in
            let old = state.settings
            change(&state.settings)
            guard state.settings != old else { return }
            if let data = try? JSONEncoder().encode(state.settings) {
                UserDefaults(suiteName: suite)?.set(data, forKey: Self.key)
            }
            for observer in state.observers.values { observer.yield(state.settings) }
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
