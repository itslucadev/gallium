import Core
import Foundation
import Hearing
import Models
import ModelsLive
import SessionLive
import Store
import Testing
import UI

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CompositionTests {
    @Test func aTypedQuestionIsAnsweredAndSpoken() async {
        let bench = Bench(FakeInstalledAgent(answer: "It is Tuesday."))
        await bench.start()
        await bench.send(.submit("What day is it?"))
        await until("answered") { bench.snapshot.outcome == .answered }
        #expect(bench.answer == "It is Tuesday.")
        #expect(bench.pilot.actions.isEmpty)
        await until("first sound") { bench.steps.all.contains(.firstSound) }
        #expect(Set([.decided, .firstText, .finished]).isSubset(of: bench.steps.all))
    }

    @Test(arguments: [true, false])
    func aRiskyStepWaitsForTheUser(isYes: Bool) async throws {
        let bench = Bench(FakeInstalledAgent(calls: [.openApp("Mail"), sending], answer: "Finished."))
        await bench.start()
        await bench.send(.submit("Send the draft"))
        await until("question") { bench.snapshot.confirmation != nil }
        #expect(bench.pilot.actions == [.openApp("Mail")])
        await bench.send(.confirm(try #require(bench.snapshot.confirmation).id, isYes))
        await until("the end") { bench.snapshot.outcome != nil }
        #expect(bench.pilot.actions == (isYes ? [.openApp("Mail"), sending] : [.openApp("Mail")]))
        #expect(bench.snapshot.confirmation == nil)
    }

    @Test func aTypedYesDoesNotCount() async {
        let bench = Bench(FakeInstalledAgent(calls: [sending], answer: "Finished."))
        await bench.start()
        await bench.send(.submit("Send the draft"))
        await until("question") { bench.snapshot.confirmation != nil }
        try? await Task.sleep(for: .milliseconds(500))
        await bench.send(.submit("yes"))
        await until("told why") { bench.snapshot.wasYesIgnored }
        #expect(bench.snapshot.confirmation != nil)
        #expect(bench.pilot.actions.isEmpty)
        await bench.composition.stop()
    }

    @Test func escTwiceStopsWithoutTheRiskyStep() async {
        let bench = Bench(FakeInstalledAgent(calls: [sending], answer: "Finished."))
        await bench.start()
        await bench.send(.submit("Send the draft"))
        await until("question") { bench.snapshot.confirmation != nil }
        bench.pilot.pressEscapeTwice()
        await until("stopped") { bench.snapshot.outcome == .stopped }
        #expect(bench.snapshot.confirmation == nil)
        #expect(bench.snapshot.state == .idle)
        #expect(bench.pilot.actions.isEmpty)
    }

    @Test func anotherProviderCountsForTheNextRequest() async {
        let claude = EndingAgent(answer: "From Claude Code.")
        let codex = EndingAgent(answer: "From Codex.")
        let bench = Bench { .agent($0.provider == ModelProvider.codex.id ? codex : claude) }
        await bench.start()
        await bench.send(.submit("Who are you?"))
        await until("first answer") { bench.answer == "From Claude Code." && bench.snapshot.outcome == .answered }

        bench.composition.setup.update { $0.model = ModelChoice(provider: ModelProvider.codex.id) }
        await until("the old agent ended") { claude.wasEnded }
        await bench.send(.submit("And now?"))
        await until("second answer") { bench.answer == "From Codex." }
        #expect(!codex.wasEnded)
    }

    /// Nothing is sent without a key, so this needs no network.
    @Test func aMissingKeyIsNamed() async {
        let keys = Keys(secrets: FakeSecretStore())
        let models = LiveModels { provider, _ in try keys.model(provider) }
        let bench = Bench { try models.route(for: $0) }
        bench.composition.setup.update { $0.model = ModelChoice(provider: ModelProvider.openRouter.id) }
        await bench.start()
        await bench.send(.submit("Hello"))
        await until("problem") { bench.snapshot.problem != nil }
        #expect(bench.snapshot.problem == .notSignedIn(service: "OpenRouter"))
    }

    @Test func aKeyThatCannotBeReadIsNotAMissingOne() async {
        let keys = Keys(secrets: LockedSecretStore())
        let models = LiveModels { provider, _ in try keys.model(provider) }
        let bench = Bench { try models.route(for: $0) }
        bench.composition.setup.update { $0.model = ModelChoice(provider: ModelProvider.openRouter.id) }
        await bench.start()
        await bench.send(.submit("Hello"))
        await until("problem") { bench.snapshot.problem != nil }
        #expect(bench.snapshot.problem != .notSignedIn(service: "OpenRouter"))
    }

    @Test func anAddressThatCannotBeUsedLeadsToTheModelSettings() async {
        let models = LiveModels { _, _ in nil }
        let bench = Bench { try models.route(for: $0) }
        bench.composition.setup.update { $0.model = ModelChoice(provider: ModelProvider.custom.id) }
        await bench.start()
        await bench.send(.submit("Hello"))
        await until("problem") { bench.snapshot.problem != nil }
        #expect(bench.snapshot.problem == .notSignedIn(service: ModelProvider.custom.name))
    }

    @Test func theListeningModeCountsAtOnce() async {
        let bench = Bench(FakeInstalledAgent(answer: ""))
        await bench.start()
        #expect(bench.hearing.commands.first == .setMode(.always))
        bench.composition.setup.update { $0.listening = .whileKeyHeld }
        await until("new mode") { bench.hearing.commands.last == .setMode(.whileKeyHeld) }
    }

    @Test func theLocalModelIsOffUntilItIsChosen() async {
        let bench = Bench(FakeInstalledAgent(answer: ""))
        await bench.start()
        #expect(!bench.localModel.isOn)
        bench.composition.setup.update { $0.usesLocalModel = true }
        await until("on") { bench.localModel.isOn }
        await bench.composition.stop()
        #expect(!bench.localModel.isOn)
    }

    @Test func theChosenSpeechModelIsUsedAtOnce() async {
        let bench = Bench(FakeInstalledAgent(answer: ""))
        await bench.start()
        await until("standard") { bench.speechModels.used == [nil] }
        bench.composition.setup.update { $0.speechModel = "parakeet-ultra" }
        await until("chosen") { bench.speechModels.used == [nil, "parakeet-ultra"] }
        // Other changes do not load it again.
        bench.composition.setup.update { $0.usesLocalModel = true }
        await until("on") { bench.localModel.isOn }
        #expect(bench.speechModels.used.count == 2)
        bench.composition.setup.update { $0.speechModel = nil }
        await until("standard again") { bench.speechModels.used.last == .some(nil) }
    }

    /// The switch and the key go through every layer around hearing.
    @Test func theTalkKeyReachesHearingWithTheMicrophoneOff() async {
        let bench = Bench(FakeInstalledAgent(answer: ""))
        await bench.start()
        await bench.send(.micOff(true))
        await bench.send(.talk(true))
        await bench.send(.talk(false))
        // The mode comes from elsewhere, at any time.
        let commands = bench.hearing.commands.filter { $0 != .setMode(.always) }
        #expect(
            commands == [.setMicrophone(isOff: false), .setMicrophone(isOff: true), .talk(true), .talk(false)])
        #expect(bench.settings.current.switches.micOff)
    }

    /// The set for UI tests with its real pilot, connected but not started: that would show windows.
    @Test func theTestRunOfTheAppFitsTogether() async throws {
        let script = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try Data(#"{"steps":[],"answer":"Script finished."}"#.utf8).write(to: script)
        defer { try? FileManager.default.removeItem(at: script) }
        let contact = SessionContact()
        let run = try #require(TestRun(arguments: ["Gallium", "-scriptedModel", script.path]))
        var parts = try run.parts(contact: contact)
        #expect(throws: Never.self) { try parts.secrets.secret(.openRouter) }
        parts.settings = FakeSettingsStore()
        parts.permissions = FakePermissionSource()
        guard case .api = try parts.route(ModelChoice()) else { return #expect(Bool(false), "not the script") }
        let composition = Composition(parts, contact: contact)
        let interface = composition.makeInterface()
        #expect(interface.session.snapshot.state == .idle)
        await composition.stop()
    }

    @Test func aMissingScriptIsAnError() throws {
        let run = try #require(TestRun(arguments: ["Gallium", "-scriptedModel", "/nowhere.json"]))
        #expect(throws: (any Error).self) { try run.parts(contact: SessionContact()) }
    }

    @Test func nothingRunsAfterTheEnd() async {
        let bench = Bench(FakeInstalledAgent(calls: [sending], answer: "Finished."))
        await bench.start()
        await until("listening") { bench.hearing.isListening }
        await bench.send(.submit("Send the draft"))
        await until("question") { bench.snapshot.confirmation != nil }
        await bench.composition.stop()
        #expect(!bench.hearing.isListening)
        #expect(bench.modelsWereEnded)
        #expect(bench.pilot.actions.isEmpty)
    }
}
