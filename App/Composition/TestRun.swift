#if DEBUG
    import Core
    import Decider
    import Foundation
    import Hearing
    import LocalModel
    import Models
    import ModelsLive
    import PilotLive
    import SessionLive
    import Store
    import UI
    import Voice

    /// A start of the app by a UI test: real windows and real control of other apps, but no network, sound or
    /// microphone, and never the user's settings or keys. Exists in debug builds only.
    struct TestRun: Equatable {
        /// Its own preferences file. It stays, because tests also check that settings survive a restart.
        static let settings = "app.getgallium.Gallium.tests"

        /// `-skipOnboarding YES`
        var skipsOnboarding = false
        /// `-scriptedModel <path>`: the steps that replace the main model.
        var script: URL?
        /// `-realModel YES`: the user's own Claude Code instead of a prepared answer. The only way to the network.
        var usesRealModel = false

        /// Nil for a normal start. Every UI test sets the language, so that alone makes it a test run too: one that
        /// forgets the other arguments must not reach the user's settings.
        init?(arguments: [String]) {
            func value(_ name: String) -> String? {
                guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
                return arguments[index + 1]
            }
            let names = ["-skipOnboarding", "-scriptedModel", "-realModel", "-AppleLanguages"]
            guard names.contains(where: arguments.contains) else { return nil }
            skipsOnboarding = value("-skipOnboarding") == "YES"
            script = value("-scriptedModel").map { URL(filePath: $0) }
            usesRealModel = value("-realModel") == "YES"
        }

        /// Throws if the script cannot be read.
        @MainActor
        func parts(contact: SessionContact) throws -> Parts {
            var decider = FakeDecisionModel()
            // As without a key: the main model decides everything and the rules alone judge the risk.
            decider.problem = .notSignedIn(service: ModelProvider.openRouter.name)
            let pilot = LiveTaskPilot(contact: contact, judge: LiveTaskPilot.judge(decider))
            let hearing = SilentHearing()
            let models = LiveModels { _, _ in nil }
            var route = ModelRoute.agent(FakeInstalledAgent(answer: "This is a test run."))
            if let script { route = .api(try ScriptedModel(file: script)) }
            return Parts(
                settings: UserDefaultsSettingsStore(suite: Self.settings), secrets: FakeSecretStore(),
                hearing: hearing, enrollment: FakeVoiceEnrollment(), voice: FakeSpeechOutput(),
                voices: FakeVoiceCatalog(), decider: decider, localModel: FakeLocalModel(),
                speechModels: FakeSpeechModels(), pilot: pilot,
                emergencyStops: pilot.stopsOnceTrusted,
                route: { [route, usesRealModel] in usesRealModel ? try models.route(for: $0) : route },
                endModels: { await models.stop() },
                services: FakeSetupServices(statuses: [ModelProvider.claudeCode.id: .ready(.plan)]),
                permissions: SystemPermissionSource())
        }
    }

    /// Always ready and never hears anything.
    private struct SilentHearing: ListeningControl {
        private let hearing = FakeUtteranceSource()

        func start() -> AsyncThrowingStream<HearingEvent, any Error> {
            defer { hearing.send(.ready) }
            return hearing.start()
        }

        func stop() async { await hearing.stop() }
        func snapshots() -> AsyncStream<ListeningSnapshot> { hearing.snapshots() }
        func levels() -> AsyncStream<Float> { hearing.levels() }
        func setMode(_ mode: ListeningMode) async {}
        func setMicrophone(isOff: Bool) async {}
        func talk(_ isDown: Bool) async {}
        func ownVoice(isAudible: Bool) async {}
        func listenDuringCall() async {}
    }
#endif
