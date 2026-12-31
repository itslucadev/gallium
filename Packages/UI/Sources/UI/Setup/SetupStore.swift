import Core
import Foundation
import Hearing
import Models
import Synchronization
import Voice

/// What the user chose while setting up, beside `AppSettings`. Never holds a secret.
public struct SetupChoices: Sendable, Codable, Equatable {
    /// Nil until the user chose one.
    public var model: ModelChoice?
    /// The own address, also while another provider is chosen: the saved key for it belongs to this address only.
    public var customAddress: URL?
    public var voice = VoiceChoice.preselected
    public var listening = ListeningMode.always
    public var confirmation = ConfirmationMode.ask
    /// A small model on this Mac does single steps.
    public var usesLocalModel = false
    /// Nil is the standard.
    public var speechModel: String?
    public var isOnboardingFinished = false
    /// The step to go on with after a restart.
    public var onboardingStep: String?
    /// Seen as granted at some time, so that a revoked one can be named.
    public var grantedPermissions: Set<Permission> = []

    public init() {}

    /// Fields missing in older versions keep their default, and so do values this version does not know.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, or fallback: Value) -> Value {
            (try? values.decodeIfPresent(Value.self, forKey: key)) ?? fallback
        }
        model = read(.model, or: nil)
        customAddress = read(.customAddress, or: nil)
        voice = read(.voice, or: voice)
        listening = read(.listening, or: listening)
        confirmation = read(.confirmation, or: confirmation)
        usesLocalModel = read(.usesLocalModel, or: false)
        speechModel = read(.speechModel, or: nil)
        isOnboardingFinished = read(.isOnboardingFinished, or: false)
        onboardingStep = read(.onboardingStep, or: nil)
        grantedPermissions = read(.grantedPermissions, or: [])
    }
}

/// Keeps the choices across restarts.
public protocol SetupStore: Sendable {
    var current: SetupChoices { get }
    func update(_ change: @Sendable (inout SetupChoices) -> Void)
    /// The current choices first, then every change. Each caller gets its own stream.
    func changes() -> AsyncStream<SetupChoices>
}

/// The choices as one value in the user defaults, or only in memory.
public final class DefaultsSetupStore: SetupStore {
    private struct State {
        var choices: SetupChoices
        var observers: [UUID: AsyncStream<SetupChoices>.Continuation] = [:]
    }

    private static let key = "setup"
    private let save: @Sendable (Data) -> Void
    private let state: Mutex<State>

    /// `suite` separates tests from the real choices; nil is the app's own domain.
    public init(suite: String? = nil) {
        let saved = UserDefaults(suiteName: suite)?.data(forKey: Self.key)
        let choices = saved.flatMap { try? JSONDecoder().decode(SetupChoices.self, from: $0) }
        state = Mutex(State(choices: choices ?? SetupChoices()))
        save = { UserDefaults(suiteName: suite)?.set($0, forKey: Self.key) }
    }

    /// For tests and previews.
    public init(inMemory choices: SetupChoices) {
        state = Mutex(State(choices: choices))
        save = { _ in }
    }

    public var current: SetupChoices { state.withLock { $0.choices } }

    public func update(_ change: @Sendable (inout SetupChoices) -> Void) {
        let (choices, observers) = state.withLock { state -> (SetupChoices, [AsyncStream<SetupChoices>.Continuation]) in
            let old = state.choices
            change(&state.choices)
            guard state.choices != old else { return (old, []) }
            if let data = try? JSONEncoder().encode(state.choices) { save(data) }
            return (state.choices, Array(state.observers.values))
        }
        // Outside the lock: waking an observer that is being cancelled waits for its `onTermination`, which needs it.
        for observer in observers { observer.yield(choices) }
    }

    public func changes() -> AsyncStream<SetupChoices> {
        let (stream, continuation) = AsyncStream<SetupChoices>.makeStream()
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.observers.removeValue(forKey: id) }
        }
        state.withLock { state in
            continuation.yield(state.choices)
            state.observers[id] = continuation
        }
        return stream
    }
}
