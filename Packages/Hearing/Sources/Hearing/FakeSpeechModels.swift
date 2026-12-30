import Core
import Synchronization

/// Speech models for tests and previews: nothing is downloaded or loaded.
public final class FakeSpeechModels: SpeechModelControl {
    private struct State {
        var snapshot: SpeechModelsSnapshot
        var used: [String?] = []
        var found: Result<SpeechModelOffer, SpeechModelRefusal> = .success(FakeSpeechModels.offer)
        var observers: [AsyncStream<SpeechModelsSnapshot>.Continuation] = []
    }

    public static let example = SpeechModelsSnapshot(
        entries: [
            .init(SpeechModel(id: "parakeet-v3", name: "Parakeet v3", size: 480_000_000, languages: 25), .ready),
            .init(SpeechModel(id: "parakeet-ultra", name: "Parakeet Ultra", size: 630_000_000, languages: 25), .absent),
        ], standard: "parakeet-v3", inUse: "parakeet-v3")

    /// One the user added.
    public static let added = SpeechModelsSnapshot.Entry(
        SpeechModel(
            id: "added", name: "some-speech-model", size: 1_020_000_000,
            origin: .init(repository: "somebody/some-speech-model", license: "cc-by-4.0")), .ready)

    public static let offer = SpeechModelOffer(
        repository: "somebody/some-speech-model", commit: String(repeating: "a", count: 40), license: "apache-2.0",
        format: "GGUF + audio mmproj",
        variants: [
            .init(id: "some-Q8_0", name: "some-speech-model-Q8_0", size: 1_020_000_000),
            .init(id: "some-Q4_K_M", name: "some-speech-model-Q4_K_M", size: 700_000_000),
        ], freeSpace: 16_000_000_000)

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

    /// What the next address leads to.
    public func find(_ found: Result<SpeechModelOffer, SpeechModelRefusal>) { state.withLock { $0.found = found } }

    public func look(at address: String) async throws -> SpeechModelOffer { try state.withLock { $0.found }.get() }

    public func add(_ variant: SpeechModelOffer.Variant, of offer: SpeechModelOffer) async throws -> String {
        let origin = SpeechModel.Origin(repository: offer.repository, license: offer.license)
        let model = SpeechModel(id: variant.id, name: variant.name, size: variant.size, origin: origin)
        show { $0.entries.append(.init(model, .absent)) }
        return variant.id
    }

    public func delete(_ id: String) async {
        show { snapshot in
            snapshot.entries.removeAll { $0.id == id && $0.model.origin != nil }
            for index in snapshot.entries.indices where snapshot.entries[index].id == id {
                snapshot.entries[index].state = .absent
            }
        }
    }

    public func stop() async {}
}
