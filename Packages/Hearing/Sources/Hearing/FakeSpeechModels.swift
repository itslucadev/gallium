import Core
import Synchronization

/// Speech models for tests and previews: nothing is downloaded or loaded.
public final class FakeSpeechModels: SpeechModelControl {
    private struct State {
        var snapshot: SpeechModelsSnapshot
        var used: [String?] = []
        var observers: [AsyncStream<SpeechModelsSnapshot>.Continuation] = []
    }

    public static let example = SpeechModelsSnapshot(
        entries: [
            .init(SpeechModel(id: "parakeet-v3", name: "Parakeet v3", size: 480_000_000, languages: 25), .ready),
            .init(SpeechModel(id: "parakeet-ultra", name: "Parakeet Ultra", size: 630_000_000, languages: 25), .absent),
            .init(
                SpeechModel(id: "qwen3-asr-1.7b", name: "Qwen3-ASR 1.7B", size: 2_540_000_000, languages: 30), .absent),
        ], standard: "parakeet-v3", inUse: "parakeet-v3")

    private let state: Mutex<State>

    public init(_ snapshot: SpeechModelsSnapshot = FakeSpeechModels.example) {
        state = Mutex(State(snapshot: snapshot))
    }

    /// Everything that was chosen.
    public var used: [String?] { state.withLock { $0.used } }

    public func show(_ change: (inout SpeechModelsSnapshot) -> Void) {
        let (snapshot, observers) = state.withLock { state in
            change(&state.snapshot)
            return (state.snapshot, state.observers)
        }
        for observer in observers { observer.yield(snapshot) }
    }

    public func snapshots() async -> AsyncStream<SpeechModelsSnapshot> {
        let (stream, continuation) = AsyncStream<SpeechModelsSnapshot>.makeStream()
        state.withLock { state in
            continuation.yield(state.snapshot)
            state.observers.append(continuation)
        }
        return stream
    }

    public func use(_ id: String?) async {
        state.withLock { $0.used.append(id) }
        show { $0.chosen = id ?? $0.standard }
    }

    public func delete(_ id: String) async {
        show { snapshot in
            for index in snapshot.entries.indices where snapshot.entries[index].id == id {
                snapshot.entries[index].state = .absent
            }
        }
    }

    public func stop() async {}
}
