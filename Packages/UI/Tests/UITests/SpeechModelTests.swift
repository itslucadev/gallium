import Core
import Hearing
import Store
import Testing
import Voice

@testable import UI

@MainActor
@Suite struct SpeechModelTests {
    private let control = FakeSpeechModels()
    private let store = DefaultsSetupStore(inMemory: SetupChoices())

    private func model(_ change: (inout SpeechModelsSnapshot) -> Void = { _ in }) -> SpeechModelSetup {
        control.show(change)
        var snapshot = FakeSpeechModels.example
        change(&snapshot)
        return SpeechModelSetup(
            control,
            setup: SetupModel(
                store: store, secrets: FakeSecretStore(), services: FakeSetupServices(), catalog: FakeVoiceCatalog()),
            snapshot: snapshot)
    }

    private func rows(_ snapshot: SpeechModelsSnapshot) -> [SpeechModelRow] {
        snapshot.entries.map { SpeechModelRow($0, in: snapshot) }
    }

    @Test func choosingIsSaved() {
        let model = model()
        model.use("parakeet-ultra")
        #expect(store.current.speechModel == "parakeet-ultra")
        #expect(control.used.isEmpty)
    }

    @Test func theStandardIsNoChoice() {
        store.update { $0.speechModel = "parakeet-ultra" }
        model { $0.chosen = "parakeet-ultra" }.use("parakeet-v3")
        #expect(store.current.speechModel == nil)
    }

    @Test(.timeLimit(.minutes(1))) func aSecondTryReachesTheModels() async {
        model { $0.chosen = "parakeet-ultra" }.use("parakeet-ultra")
        while control.used != ["parakeet-ultra"] { await Task.yield() }
    }

    @Test(.timeLimit(.minutes(1))) func cancellingTheChosenOneGoesBackToTheOneInUse() async {
        store.update { $0.speechModel = "qwen3-asr-1.7b" }
        let model = model {
            $0.chosen = "qwen3-asr-1.7b"
            $0.inUse = "parakeet-ultra"
            $0.entries[2].state = .downloading(0.5)
        }
        let watching = Task { await model.watch() }
        defer { watching.cancel() }
        model.delete("qwen3-asr-1.7b")
        #expect(store.current.speechModel == "parakeet-ultra")
        while model.snapshot?["qwen3-asr-1.7b"]?.state != .absent { await Task.yield() }
    }

    @Test func everyRowSaysWhatIsTrue() {
        var snapshot = FakeSpeechModels.example
        #expect(rows(snapshot) == [.inUse, .absent, .absent])
        snapshot.chosen = "parakeet-ultra"
        snapshot.entries[1].state = .downloading(0.5)
        snapshot.entries[2].state = .ready
        #expect(
            rows(snapshot) == [
                .ready(canDelete: false), .downloading(0.5, canDelete: true), .ready(canDelete: true),
            ])
        snapshot.entries[1].state = .ready
        #expect(rows(snapshot)[1] == .chosen)
        snapshot.entries[1].state = .broken
        #expect(rows(snapshot)[1] == .broken)
        // The standard comes back by itself, and nobody can stop that.
        snapshot.entries[0].state = .downloading(0.5)
        #expect(rows(snapshot)[0] == .downloading(0.5, canDelete: false))
        snapshot.entries[0].state = .failed(.offline)
        #expect(rows(snapshot)[0] == .failed(.offline, canDelete: false))
        #expect(SpeechModelSection.problem(.broken, snapshot)?.string.contains("Parakeet v3") == true)
    }

    @Test func saysWhatHelps() {
        let texts = [Problem.offline, SpeechModelState.diskFull, .stuck].map {
            SpeechModelSection.problem(.failed($0, canDelete: true), FakeSpeechModels.example)?.string
        }
        #expect(Set(texts).count == 3 && !texts.contains(nil))
    }
}
