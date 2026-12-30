import Core
import DeciderLive
import Foundation
import Hearing
import Models
import Store
import Synchronization
import Testing
import UI
import Voice

@testable import SessionLive

struct KeysTests {
    private func keys(_ secrets: [SecretName: String]) -> Keys {
        Keys(secrets: FakeSecretStore(secrets.mapValues { Secret($0) }))
    }

    private func bound(to address: String) throws -> String {
        BoundKey("k", for: try #require(URL(string: address).flatMap(APIOrigin.init))).stored
    }

    @Test func aMissingKeyIsNil() throws {
        let keys = keys([:])
        #expect(try keys.model(.openRouter) == nil)
        #expect(try keys.model(.custom) == nil)
        #expect(try keys.decision() == nil)
        #expect(try keys.voice() == nil)
    }

    @Test func eachServiceGetsItsOwnKey() throws {
        let keys = keys([
            .openRouter: try bound(to: "https://openrouter.ai/api/v1"),
            .customAPI: try bound(to: "http://localhost:1234/v1"), .elevenLabs: "v",
        ])
        #expect(try keys.decision() == "k")
        #expect(try keys.voice() == "v")
        #expect(try keys.model(.custom)?.origin.description == "http://localhost:1234")
        #expect(try keys.model(.openRouter)?.origin.description == "https://openrouter.ai:443")
    }

    @Test func aBareKeyThrows() {
        let keys = keys([.openRouter: "bare", .customAPI: "bare"])
        #expect(throws: Keys.Unreadable.unbound) { try keys.model(.openRouter) }
        #expect(throws: Keys.Unreadable.unbound) { try keys.model(.custom) }
        #expect(throws: Keys.Unreadable.unbound) { try keys.decision() }
    }

    @Test func theDecisionModelNeverGetsAKeyOfAnotherAddress() throws {
        let keys = keys([.openRouter: try bound(to: "https://example.com")])
        #expect(throws: Keys.Unreadable.foreign) { try keys.decision() }
    }

    @Test func aLockedKeychainThrows() {
        let keys = Keys(secrets: LockedSecretStore())
        #expect(throws: LockedSecretStore.Locked.self) { try keys.decision() }
        #expect(throws: LockedSecretStore.Locked.self) { try keys.model(.custom) }
        #expect(throws: LockedSecretStore.Locked.self) { try keys.voice() }
    }
}

struct SettingsSetupStoreTests {
    @Test func everythingComesBack() {
        let settings = FakeSettingsStore()
        SettingsSetupStore(settings).update {
            $0.customAddress = URL(string: "http://localhost:1234/v1")
            $0.model = ModelChoice(provider: "custom", model: "m", address: $0.customAddress)
            $0.voice = .system(id: "anna")
            $0.listening = .whileKeyHeld
            $0.confirmation = .auto
            $0.usesLocalModel = true
            $0.speechModel = "parakeet-ultra"
            $0.isOnboardingFinished = true
            $0.onboardingStep = "voice"
            $0.grantedPermissions = [.microphone]
        }
        let current = SettingsSetupStore(settings).current
        #expect(current.model?.address == URL(string: "http://localhost:1234/v1"))
        #expect(current.model?.model == "m")
        #expect(current.voice == .system(id: "anna"))
        #expect(current.listening == .whileKeyHeld)
        #expect(current.confirmation == .auto)
        #expect(current.usesLocalModel)
        #expect(current.speechModel == "parakeet-ultra")
        #expect(current.isOnboardingFinished)
        #expect(current.onboardingStep == "voice")
        #expect(current.grantedPermissions == [.microphone])
    }

    @Test func withoutAChoiceTheDefaultsCount() {
        let store = SettingsSetupStore(FakeSettingsStore())
        #expect(store.current == SetupChoices())
        #expect(store.current.listening == .always)
        #expect(store.current.confirmation == .ask)
        #expect(store.model == ModelChoice())
    }

    @Test func unknownValuesStayUntilTheUserChanges() {
        var settings = AppSettings()
        settings.voice = "telepathy:1"
        settings.listening = "sometimes"
        settings.confirmation = "whenever"
        let store = FakeSettingsStore(settings)
        let setup = SettingsSetupStore(store)
        #expect(setup.current.voice == .preselected)
        #expect(setup.current.listening == .always)
        #expect(setup.current.confirmation == .ask, "in doubt the careful one")
        setup.update { $0.isOnboardingFinished = true }
        #expect(store.current.voice == "telepathy:1")
        #expect(store.current.listening == "sometimes")
        setup.update { $0.listening = .whileKeyHeld }
        #expect(store.current.listening == "whileKeyHeld")
    }

    @Test(.timeLimit(.minutes(1))) func otherSettingsAreNoChange() async {
        let settings = FakeSettingsStore()
        let store = SettingsSetupStore(settings)
        var changes = store.changes().makeAsyncIterator()
        _ = await changes.next()
        settings.update { $0.switches.micOff = true }
        store.update { $0.listening = .whileKeyHeld }
        #expect(await changes.next()?.listening == .whileKeyHeld)
    }
}

struct TestRunTests {
    @Test func aNormalStartIsNoTestRun() {
        #expect(TestRun(arguments: ["Gallium"]) == nil)
        #expect(TestRun(arguments: ["Gallium", "-NSDocumentRevisionsDebugMode", "YES"]) == nil)
    }

    @Test func readsTheArguments() throws {
        let run = try #require(
            TestRun(arguments: ["Gallium", "-skipOnboarding", "YES", "-scriptedModel", "/tmp/script.json"]))
        #expect(run.skipsOnboarding)
        #expect(run.script?.path == "/tmp/script.json")
        #expect(!run.usesRealModel)
    }

    @Test func aUITestThatOnlySetsTheLanguageIsATestRunToo() throws {
        let run = try #require(TestRun(arguments: ["Gallium", "-AppleLanguages", "(en)"]))
        #expect(!run.skipsOnboarding)
        #expect(run.script == nil)
    }

    @Test func testSettingsAreNotTheUsers() {
        #expect(TestRun.settings != "app.getgallium.Gallium")
    }
}

struct InstanceLockTests {
    @Test func onlyOneHasTheLock() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "gallium-\(UUID().uuidString)/lock")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(await InstanceLock.take(file, waiting: .zero))
        #expect(await !InstanceLock.take(file, waiting: .milliseconds(150)))
    }
}

struct MeasuringTests {
    @Test func hearingAndDecisionAreTimed() {
        let steps = Steps()
        let latency = Latency(record: steps.add)
        latency.heard(.utterance(Utterance(text: "open", isFinal: false, ended: .now)))
        #expect(steps.all.isEmpty)
        latency.heard(.utterance(Utterance(text: "open Safari", isFinal: true, ended: .now)))
        #expect(steps.all == [.hearing])
    }

    @Test func onlyTheFirstSoundOfARequestCounts() {
        let steps = Steps()
        let latency = Latency(record: steps.add)
        latency.spoke(.started)
        latency.session(SessionTiming(step: .decided, elapsed: .zero))
        latency.spoke(.started)
        latency.spoke(.started)
        #expect(steps.all == [.decided, .firstSound])
    }

    @Test func aStoppedRequestHasNoFirstSound() {
        let steps = Steps()
        let latency = Latency(record: steps.add)
        latency.session(SessionTiming(step: .decided, elapsed: .zero))
        latency.session(SessionTiming(step: .cancelled, elapsed: .zero))
        latency.spoke(.started)
        #expect(steps.all == [.decided, .cancelled])
    }
}
