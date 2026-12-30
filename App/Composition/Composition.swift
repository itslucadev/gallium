import Core
import Decider
import Foundation
import Hearing
import LocalModel
import Models
import Pilot
import SessionLive
import Store
import UI
import Voice

/// The implementations Gallium is made of. There is one set for real use, one for test runs of the app, and fakes in
/// the unit tests.
struct Parts {
    var settings: any SettingsStore
    var secrets: any SecretStore
    var hearing: any ListeningControl
    var enrollment: any VoiceEnrollment
    var voice: any SpeechOutput
    var voices: any VoiceCatalog
    /// Loudness of Gallium's voice for the orb.
    var voiceLevels: AsyncStream<Float>?
    var decider: any DecisionModel
    /// Switches on what `decider` uses for single steps.
    var localModel: any LocalModelControl
    /// Decides what `hearing` understands speech with.
    var speechModels: any SpeechModelControl
    var pilot: any TaskPilot
    var emergencyStops: @Sendable () -> AsyncStream<Void>
    var route: @Sendable (ModelChoice) throws -> ModelRoute
    /// Ends every agent and what it started.
    var endModels: @Sendable () async -> Void
    var services: any SetupServices
    var permissions: any PermissionSource
}

/// Connects the parts and starts and ends them in the right order.
@MainActor
final class Composition {
    let session: LiveSession
    let setup: SettingsSetupStore
    private let parts: Parts
    private nonisolated let hearing: any ListeningControl
    private nonisolated let voice: any SpeechOutput
    private nonisolated let localModel: any LocalModelControl
    private nonisolated let speechModels: any SpeechModelControl
    private nonisolated let endModels: @Sendable () async -> Void

    /// `contact` is the one that the pilot in `parts` asks the user through.
    init(_ parts: Parts, contact: SessionContact, latency: Latency = Latency()) {
        self.parts = parts
        hearing = parts.hearing
        voice = parts.voice
        localModel = parts.localModel
        speechModels = parts.speechModels
        endModels = parts.endModels
        let setup = SettingsSetupStore(parts.settings)
        self.setup = setup
        session = LiveSession(
            SessionParts(
                hearing: MeasuredHearing(hearing: parts.hearing, latency: latency), decider: parts.decider,
                pilot: parts.pilot, voice: MeasuredVoice(voice: parts.voice, latency: latency),
                settings: parts.settings, contact: contact, emergencyStops: parts.emergencyStops,
                mainModel: { [route = parts.route] in
                    let choice = setup.model
                    do {
                        return MainModel(route: try route(choice), name: choice.model)
                    } catch is AddressProblem {
                        // Leads to the settings of the main model, where the address is explained.
                        throw Problem.notSignedIn(service: ModelProvider.custom.name)
                    }
                }), measure: latency.session)
    }

    /// Call it once.
    func makeInterface(app: AppDetails = AppDetails()) -> GalliumInterface {
        GalliumInterface(
            InterfaceParts(
                session: session, settings: parts.settings, secrets: parts.secrets, setup: setup,
                services: parts.services, voices: parts.voices, localModel: localModel,
                speechModels: speechModels, enrollment: parts.enrollment, permissions: parts.permissions,
                microphoneLevels: hearing.levels(),
                voiceLevels: parts.voiceLevels, app: app))
    }

    func start() async {
        // First, so that hearing gets ready only once.
        await hearing.setMode(setup.current.listening)
        Task { [weak self, setup] in
            var model = setup.model
            for await choices in setup.changes() {
                guard let self else { return }
                await hearing.setMode(choices.listening)
                if setup.model.provider != model.provider { endWhenIdle(model) }
                model = setup.model
            }
        }
        // By itself, since switching it off waits for its process to end.
        Task { [setup, localModel] in
            var isOn: Bool?
            for await choices in setup.changes() where choices.usesLocalModel != isOn {
                isOn = choices.usesLocalModel
                await localModel.setOn(choices.usesLocalModel)
            }
        }
        // By itself too: loading takes seconds, and until then the old one goes on.
        Task { [setup, speechModels] in
            var chosen: String??
            for await choices in setup.changes() where choices.speechModel != chosen {
                chosen = choices.speechModel
                await speechModels.use(choices.speechModel)
            }
        }
        await session.start()
    }

    /// Ends everything that would go on without Gallium or hold a device. Needs nothing from the main thread, which may
    /// be busy with quitting.
    nonisolated func stop() async {
        await session.send(.stop)
        await withTaskGroup { [hearing, voice, localModel, speechModels, endModels] group in
            group.addTask { await hearing.stop() }
            group.addTask { await voice.stop() }
            group.addTask { await localModel.stop() }
            group.addTask { await speechModels.stop() }
            group.addTask { await endModels() }
        }
    }

    /// Ends the agent of a provider that is not used any more, but never in the middle of a request.
    private func endWhenIdle(_ choice: ModelChoice) {
        Task { [session, setup, route = parts.route] in
            for await snapshot in session.snapshots() where [.idle, .done, .error].contains(snapshot.state) { break }
            guard setup.model.provider != choice.provider, case .agent(let agent)? = try? route(choice) else { return }
            await agent.stop()
        }
    }
}
