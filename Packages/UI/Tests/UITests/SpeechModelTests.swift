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
        store.update { $0.speechModel = "added" }
        let model = model {
            $0.entries.append(.init(FakeSpeechModels.added.model, .downloading(0.5)))
            $0.chosen = "added"
            $0.inUse = "parakeet-ultra"
        }
        let watching = Task { await model.watch() }
        defer { watching.cancel() }
        model.delete("added")
        #expect(store.current.speechModel == "parakeet-ultra")
        while model.snapshot?["added"] != nil { await Task.yield() }
    }

    @Test(.timeLimit(.minutes(1))) func aFoundModelIsAddedAndChosen() async {
        let model = model()
        model.search.look()
        #expect(model.search.phase == .idle)
        model.search.address = "somebody/some-speech-model"
        model.search.look()
        while model.search.phase == .looking { await Task.yield() }
        #expect(model.search.phase == .found(FakeSpeechModels.offer))
        #expect(model.search.variant == FakeSpeechModels.offer.variants[0])
        model.search.variant = FakeSpeechModels.offer.variants[1]
        model.addFound()
        while store.current.speechModel == nil { await Task.yield() }
        #expect(store.current.speechModel == FakeSpeechModels.offer.variants[1].id)
        #expect(model.search.address.isEmpty && model.search.phase == .idle)
    }

    @Test(.timeLimit(.minutes(1))) func whatCannotBeUsedIsExplained() async {
        let search = SpeechModelSearch(control)
        control.find(.failure(.needsSignIn))
        search.address = "a/b"
        search.look()
        while search.phase == .looking { await Task.yield() }
        #expect(search.phase == .refused(.needsSignIn))
        // Another address, another answer.
        search.address = "a/c"
        #expect(search.phase == .idle)
        let all: [SpeechModelRefusal] = [
            .notAnAddress, .notHuggingFace, .notFound, .needsSignIn, .unsupported(found: "X", supported: ["Y"]),
            .unsupported(found: nil, supported: ["Y"]), .problem(.offline),
        ]
        let texts = all.map { SpeechModelSearchSection.message($0).string }
        #expect(Set(texts).count == all.count && !texts.contains { $0.contains("speechModel.") })
    }

    @Test func whatDoesNotFitIsNotDownloaded() async {
        let offer = SpeechModelOffer(
            repository: "a/b", commit: "c", license: nil, format: "F", variants: [.init(id: "1", name: "1", size: 10)],
            freeSpace: 9)
        let search = SpeechModelSearch(control, address: "a/b", phase: .found(offer))
        #expect(await search.add() == nil)
        #expect(search.phase == .found(offer))
    }

    @Test func everyRowSaysWhatIsTrue() {
        var snapshot = FakeSpeechModels.example
        #expect(rows(snapshot) == [.inUse, .absent(canDelete: false)])
        snapshot.entries.append(.init(FakeSpeechModels.added.model, .absent))
        #expect(rows(snapshot)[2] == .absent(canDelete: true))
        snapshot.entries[2].state = .ready
        snapshot.chosen = "parakeet-ultra"
        snapshot.entries[1].state = .downloading(0.5)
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
        // Nobody measured it, so there is its origin instead of a number of languages.
        let facts = SpeechModelSection.facts(FakeSpeechModels.added.model).string
        #expect(facts.contains("somebody/some-speech-model") && facts.contains("cc-by-4.0"))
        #expect(SpeechModelSection.problem(.broken, snapshot)?.string.contains("Parakeet v3") == true)
    }

    @Test func saysWhatHelps() {
        let texts = [Problem.offline, SpeechModelState.diskFull, .stuck].map {
            SpeechModelSection.problem(.failed($0, canDelete: true), FakeSpeechModels.example)?.string
        }
        #expect(Set(texts).count == 3 && !texts.contains(nil))
    }
}
