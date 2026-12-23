import Foundation
import Synchronization

/// AppSettings for tests and previews: in memory only.
public final class FakeSettingsStore: SettingsStore {
    private struct State {
        var settings: AppSettings
        var observers: [AsyncStream<AppSettings>.Continuation] = []
    }

    private let state: Mutex<State>

    public init(_ settings: AppSettings = AppSettings()) {
        state = Mutex(State(settings: settings))
    }

    public var current: AppSettings { state.withLock { $0.settings } }

    public func update(_ change: @Sendable (inout AppSettings) -> Void) {
        state.withLock { state in
            change(&state.settings)
            for observer in state.observers { observer.yield(state.settings) }
        }
    }

    public func changes() -> AsyncStream<AppSettings> {
        let (stream, continuation) = AsyncStream<AppSettings>.makeStream()
        state.withLock { state in
            continuation.yield(state.settings)
            state.observers.append(continuation)
        }
        return stream
    }
}

/// Secrets for tests and previews: in memory only.
public final class FakeSecretStore: SecretStore {
    private let secrets: Mutex<[SecretName: Secret]>

    public init(_ secrets: [SecretName: Secret] = [:]) {
        self.secrets = Mutex(secrets)
    }

    public func secret(_ name: SecretName) throws -> Secret? { secrets.withLock { $0[name] } }
    public func save(_ secret: Secret, as name: SecretName) throws { secrets.withLock { $0[name] = secret } }
    public func remove(_ name: SecretName) throws { secrets.withLock { _ = $0.removeValue(forKey: name) } }
}
