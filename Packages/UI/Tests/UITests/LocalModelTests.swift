import Core
import LocalModel
import Store
import Testing
import Voice

@testable import UI

@MainActor
@Suite struct LocalModelTests {
    private let control = FakeLocalModel()
    private let store = DefaultsSetupStore(inMemory: SetupChoices())

    private func model(key: Bool) throws -> LocalModelSetup {
        let secrets = FakeSecretStore()
        if key { try secrets.save(Secret("sk-test"), as: .openRouter) }
        return LocalModelSetup(
            control,
            setup: SetupModel(
                store: store, secrets: secrets, services: FakeSetupServices(), catalog: FakeVoiceCatalog()))
    }

    @Test func isOffUntilSomebodyChoosesIt() throws {
        let model = try model(key: true)
        #expect(!model.isOn)
        model.isOn = true
        #expect(store.current.usesLocalModel)
    }

    @Test func isOfNoUseWithoutTheDecisionModel() throws {
        #expect(try !model(key: false).hasKey)
        #expect(try model(key: true).hasKey)
    }

    @Test(.timeLimit(.minutes(1))) func showsTheDownloadAndDeletesIt() async throws {
        let model = try model(key: true)
        let watching = Task { await model.watch() }
        defer { watching.cancel() }
        model.isOn = true
        control.show(.downloading(0.5))
        while model.state != .downloading(0.5) { await Task.yield() }
        control.show(.ready)
        while model.state != .ready { await Task.yield() }
        model.delete()
        #expect(!store.current.usesLocalModel)
        while model.state != .absent { await Task.yield() }
    }

    @Test func saysWhatHelps() {
        let texts = [Problem.offline, LocalModelState.diskFull, .stuck].map { LocalModelSection.text(of: $0).string }
        #expect(Set(texts).count == 3)
    }
}
