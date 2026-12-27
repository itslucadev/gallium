import Core
import Foundation
import Hearing
import Models
import Session
import Store
import Synchronization
import Testing
import Voice

@testable import UI

@MainActor
struct SetupTests {
    private let store = DefaultsSetupStore(inMemory: SetupChoices())
    private let secrets = FakeSecretStore()

    private func model(_ services: FakeSetupServices = FakeSetupServices()) -> SetupModel {
        SetupModel(store: store, secrets: secrets, services: services, catalog: FakeVoiceCatalog())
    }

    @Test func choicesSurviveARestart() throws {
        let suite = "app.getgallium.tests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        DefaultsSetupStore(suite: suite).update {
            $0.model = ModelChoice(provider: "codex")
            $0.voice = .system(id: "anna")
            $0.onboardingStep = "voice"
        }
        let read = DefaultsSetupStore(suite: suite).current
        #expect(read.model?.provider == "codex")
        #expect(read.voice == .system(id: "anna"))
        #expect(read.onboardingStep == "voice")
    }

    @Test func unknownValuesFallBackAndTheRestIsKept() throws {
        let old = Data(#"{"listening":"telepathy","isOnboardingFinished":true,"voice":42}"#.utf8)
        let choices = try JSONDecoder().decode(SetupChoices.self, from: old)
        #expect(choices.listening == .always)
        #expect(choices.voice == .preselected)
        #expect(choices.isOnboardingFinished)
    }

    @Test func theFirstReadyAgentIsChosenByItself() async {
        let setup = model(FakeSetupServices(statuses: ["codex": .ready(.plan), "antigravity": .ready(.plan)]))
        await setup.findAgents()
        #expect(setup.choices.model?.provider == "codex")
        #expect(setup.modelCheck == .ready(.plan))
    }

    @Test func theModelOfAnAgentCanBeChosen() async {
        let setup = model(FakeSetupServices(statuses: ["codex": .ready(.plan)], names: ["small", "large"]))
        await setup.findAgents()
        #expect(setup.modelNames == ["small", "large"])
        setup.chooseModel("large")
        #expect(store.current.model == ModelChoice(provider: "codex", model: "large"))
        setup.choose(.claudeCode)
        #expect(setup.modelNames.isEmpty, "the list belongs to the other provider")
        #expect(setup.choices.model?.model == nil)
    }

    @Test func anExperimentalAgentIsNeverChosenByItself() async {
        let setup = model(FakeSetupServices(statuses: ["antigravity": .ready(.plan)]))
        await setup.findAgents()
        #expect(setup.choices.model == nil)
        #expect(!setup.modelCheck.isReady)
    }

    @Test func aRejectedKeyIsNotSaved() async throws {
        let setup = model(FakeSetupServices(problem: .invalidKey(service: "OpenRouter")))
        #expect(await setup.save("sk-test", as: .openRouter) == false)
        #expect(try secrets.secret(.openRouter) == nil)
        guard case .failed = setup.keyChecks[.openRouter] else { return #expect(Bool(false), "no reason shown") }
    }

    @Test func aKeyThatWorksIsSavedWithoutSpaces() async throws {
        let setup = model()
        #expect(await setup.save(" sk-test\n", as: .elevenLabs))
        #expect(try secrets.secret(.elevenLabs) == Secret("sk-test"))
        #expect(setup.voiceProvider == .elevenLabs)
        setup.remove(.elevenLabs)
        #expect(setup.savedKeys.isEmpty)
        #expect(setup.voiceProvider == .system)
    }

    /// A step that is left cancels its task, while the next one already waits for the same list.
    @Test func aViewThatGoesAwayLeavesNoFailureBehind() async {
        let catalog = SlowCatalog()
        let setup = SetupModel(store: store, secrets: secrets, services: FakeSetupServices(), catalog: catalog)
        let left = Task { await setup.loadVoices(from: .elevenLabs) }
        while catalog.requests.withLock({ $0 }) == 0 { await Task.yield() }
        let shown = Task { await setup.loadVoices(from: .elevenLabs) }
        await Task.yield()
        left.cancel()
        await left.value
        await shown.value
        #expect(setup.voices[.elevenLabs] == .loaded([]))
        #expect(catalog.requests.withLock { $0 } == 1)
    }

    @Test func afterAFailureTheVoicesCanBeLoadedAgain() async {
        let catalog = SlowCatalog(failures: 1)
        let setup = SetupModel(store: store, secrets: secrets, services: FakeSetupServices(), catalog: catalog)
        await setup.loadVoices(from: .elevenLabs)
        guard case .failed = setup.voices[.elevenLabs] else { return #expect(Bool(false), "no reason shown") }
        await setup.loadVoices(from: .elevenLabs)
        #expect(setup.voices[.elevenLabs] == .loaded([]))
    }

    @Test func aCheckThatIsLeftStillEnds() async throws {
        store.update { $0.model = ModelChoice(provider: ModelProvider.openRouter.id) }
        try secrets.save(Secret("sk-test"), as: .openRouter)
        let setup = model()
        let left = Task { await setup.findAgents() }
        left.cancel()
        await left.value
        #expect(setup.modelCheck == .ready(.metered))
    }

    @Test func aKeyThatCannotBeReadIsNotAMissingOne() {
        struct LockedSecretStore: SecretStore {
            func secret(_ name: SecretName) throws -> Secret? { throw CocoaError(.fileReadNoPermission) }
            func save(_ secret: Secret, as name: SecretName) throws {}
            func remove(_ name: SecretName) throws {}
        }
        let setup = SetupModel(
            store: store, secrets: LockedSecretStore(), services: FakeSetupServices(), catalog: FakeVoiceCatalog())
        #expect(setup.savedKeys.contains(.openRouter))
        #expect(setup.savedKeys.contains(.elevenLabs))
    }

    @Test func aNewAddressNeverGetsTheOldKey() async throws {
        let setup = model()
        setup.address = "https://one.example.com/v1"
        setup.useAddress()
        #expect(await setup.save("sk-one", as: .customAPI))
        #expect(try secrets.secret(.customAPI) == Secret("sk-one for https://one.example.com/v1"))
        setup.useAddress()
        #expect(setup.savedKeys == [.customAPI])
        // Also after a detour to another provider.
        setup.choose(.claudeCode)
        setup.choose(.custom)
        #expect(setup.choices.model?.address?.host() == "one.example.com")
        setup.address = "https://two.example.com/v1"
        setup.useAddress()
        #expect(setup.savedKeys.isEmpty)
        #expect(try secrets.secret(.customAPI) == nil)
        #expect(setup.choices.model?.address?.host() == "two.example.com")
    }

    @Test func aKeyForTheSameAddressKeepsTheModel() async throws {
        let setup = model()
        setup.address = "https://one.example.com/v1"
        setup.useAddress()
        setup.change { $0.model?.model = "small" }
        #expect(await setup.save("sk-one", as: .customAPI))
        #expect(setup.choices.model?.model == "small")
        setup.address = "https://two.example.com/v1"
        #expect(await setup.save("sk-two", as: .customAPI))
        #expect(setup.choices.model?.model == nil)
    }

    @Test func enrollmentShowsWhyASentenceHasToBeReadAgain() async {
        let microphone = Microphone(id: "1", name: "Mac")
        let enrollment = EnrollmentModel(
            enrollment: FakeVoiceEnrollment(events: [
                .read(sentence: "One", number: 1, of: 5), .tryAgain(.tooQuiet),
                .read(sentence: "One", number: 1, of: 5),
            ]))
        var phases: [EnrollmentModel.Phase] = []
        enrollment.start(in: Locale.Language(identifier: "en"))
        #expect(
            await eventually {
                if phases.last != enrollment.phase { phases.append(enrollment.phase) }
                return !enrollment.isRunning
            })
        #expect(enrollment.phase == .idle)

        let live = EnrollmentModel(
            enrollment: FakeVoiceEnrollment(events: [
                .read(sentence: "One two", number: 1, of: 5), .hearing(isSpeaking: true, words: 2),
                .read(sentence: "Three", number: 2, of: 5), .hearing(isSpeaking: true, words: 0),
            ]))
        live.start(in: Locale.Language(identifier: "en"))
        #expect(await eventually { !live.isRunning })
        #expect(live.isPraised && live.isSpeaking && live.words == 0)

        let good = EnrollmentModel(enrollment: FakeVoiceEnrollment(events: [.finished(microphone)]))
        good.start(in: Locale.Language(identifier: "en"))
        #expect(await eventually { good.phase == .finished(microphone) && good.microphones == [microphone] })
    }

    @Test func aLanguageCanBeSkippedOnce() async {
        let german = Locale.Language(identifier: "de")
        let enrollment = SkippingEnrollment()
        let model = EnrollmentModel(enrollment: enrollment)
        model.start(in: german)
        #expect(await eventually { model.skippable == german })
        model.skipLanguage()
        model.skipLanguage()
        #expect(await eventually { model.phase == .reading(sentence: "Two", number: 1, count: 3, hint: nil) })
        #expect(model.skippable == nil)
        #expect(enrollment.skipped == [german])
        model.cancel()
    }

    @Test func aVoiceprintFromOldSentencesIsNamed() async {
        let (old, new) = (Microphone(id: "1", name: "Mac"), Microphone(id: "2", name: "Headset"))
        let model = EnrollmentModel(
            enrollment: FakeVoiceEnrollment(events: [.finished(old), .finished(new)], outdated: [old]))
        await model.load()
        #expect(model.microphones == [old, new] && model.outdated == [old])
    }
}

/// Waits at the first sentence until its language is skipped.
private final class SkippingEnrollment: VoiceEnrollment {
    private let state = Mutex<([Locale.Language], AsyncThrowingStream<EnrollmentEvent, any Error>.Continuation?)>(
        ([], nil))
    var skipped: [Locale.Language] { state.withLock { $0.0 } }

    func enroll(in language: Locale.Language) -> AsyncThrowingStream<EnrollmentEvent, any Error> {
        AsyncThrowingStream { events in
            state.withLock { $0.1 = events }
            events.yield(.language(language, canSkip: true))
            events.yield(.read(sentence: "One", number: 1, of: 6))
        }
    }

    func skipSentences(in language: Locale.Language) async {
        state.withLock {
            $0.0.append(language)
            $0.1?.yield(.language(Locale.Language(identifier: "en"), canSkip: false))
            $0.1?.yield(.read(sentence: "Two", number: 1, of: 3))
        }
    }

    func enrolledMicrophones() async throws -> [Microphone] { [] }
    func outdatedMicrophones() async throws -> [Microphone] { [] }
    func forgetVoice(for microphone: Microphone?) async throws {}
}

@MainActor
struct PermissionTests {
    private let store = DefaultsSetupStore(inMemory: SetupChoices())

    @Test func theNextMissingOneIsHighlighted() {
        let source = FakePermissionSource([.accessibility: .granted, .systemAudio: .unknown])
        let model = PermissionModel(source: source, store: store)
        #expect(model.next == .screenRecording)
        source.statuses[.screenRecording] = .granted
        model.refresh()
        #expect(model.next == .microphone)
        #expect(model.canAct)
        source.statuses[.microphone] = .granted
        model.refresh()
        #expect(model.next == nil)
    }

    @Test func systemAudioIsAskedForLikeTheOthers() {
        let source = FakePermissionSource([
            .accessibility: .granted, .screenRecording: .granted, .microphone: .granted,
        ])
        #expect(PermissionModel(source: source, store: store).next == .systemAudio)
        // Reads the real one; it must answer without a prompt.
        #expect(SystemAudioPermission.status != .unknown)
    }

    @Test func theHelperClosesWhenThePermissionIsThere() async {
        let source = FakePermissionSource()
        let model = PermissionModel(source: source, store: store)
        model.request(.accessibility)
        #expect(model.requested == .accessibility)
        #expect(await eventually { source.requests == [.accessibility] })
        #expect(source.finishes == 0)
        source.statuses[.accessibility] = .granted
        model.refresh()
        #expect(model.requested == nil)
        #expect(source.finishes == 1)
    }

    @Test func aRevokedPermissionIsNamedEvenAfterARestart() {
        let source = FakePermissionSource([.accessibility: .granted])
        #expect(PermissionModel(source: source, store: store).revoked.isEmpty)
        source.statuses[.accessibility] = .missing
        let model = PermissionModel(source: source, store: store)
        #expect(model.revoked == [.accessibility])
        model.forgetRevoked(.accessibility)
        #expect(model.revoked.isEmpty)
    }
}

@MainActor
struct OnboardingTests {
    private let store = DefaultsSetupStore(inMemory: SetupChoices())

    private func onboarding(
        _ services: FakeSetupServices = FakeSetupServices(), session: SessionModel, close: @escaping () -> Void = {}
    ) -> OnboardingModel {
        OnboardingModel(
            setup: SetupModel(
                store: store, secrets: FakeSecretStore(), services: services, catalog: FakeVoiceCatalog()),
            permissions: PermissionModel(source: FakePermissionSource(), store: store),
            enrollment: EnrollmentModel(enrollment: FakeVoiceEnrollment()), session: session, close: close)
    }

    @Test func itGoesOnWhereItStopped() async {
        let (_, session) = await session(showing: SessionSnapshot())
        let first = onboarding(session: session)
        #expect(first.step == .welcome)
        first.goOn()
        first.goOn()
        #expect(first.step == .permissions)
        #expect(onboarding(session: session).step == .permissions)
        first.goBack()
        #expect(first.step == .dryRun)
    }

    @Test func everythingButTheModelCanBeSkippedAndItEndsWithARequest() async {
        let (controller, session) = await session(showing: SessionSnapshot())
        var isClosed = false
        let model = onboarding(
            FakeSetupServices(statuses: ["claude-code": .ready(.plan)]), session: session, close: { isClosed = true })
        while model.step != .model { model.goOn() }
        model.goOn()
        #expect(model.step == .model)
        await model.setup.findAgents()
        while model.step != .firstRequest { model.goOn() }
        #expect(!model.isDone)

        controller.show(
            SessionSnapshot(
                entries: [Entry(role: .user, text: "Hi"), Entry(role: .assistant, text: "Hello")], outcome: .answered))
        #expect(await eventually { model.isDone })
        model.goOn()
        #expect(isClosed)
        #expect(store.current.isOnboardingFinished)
        #expect(store.current.onboardingStep == nil)
    }
}

private final class SlowCatalog: VoiceCatalog {
    let requests = Mutex(0)
    private let failures: Int

    init(failures: Int = 0) { self.failures = failures }

    func voices(from provider: VoiceProvider) async throws -> [SpokenVoice] {
        let number = requests.withLock {
            $0 += 1
            return $0
        }
        try await Task.sleep(for: .milliseconds(50))
        if number <= failures { throw Problem.unavailable(service: "ElevenLabs") }
        return []
    }

    func preview(_ voice: SpokenVoice, in language: Locale.Language) -> AsyncThrowingStream<SpeechEvent, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
