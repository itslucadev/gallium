import AVFoundation
import ApplicationServices
import DeciderLive
import HearingLive
import LocalModelLive
import Models
import ModelsLive
import PilotLive
import SessionLive
import Store
import UI
import Voice
import VoiceLive

extension Parts {
    /// Everything real.
    @MainActor
    static func live(contact: SessionContact, latency: Latency) -> Parts {
        let settings = UserDefaultsSettingsStore()
        let setup = SettingsSetupStore(settings)
        let secrets = KeychainSecretStore()
        let keys = Keys(secrets: secrets)
        let models = LiveModels { provider, _ in try keys.model(provider) }
        let localModel = LiveLocalModel()
        let decider = JevDecisionModel(key: keys.decision, local: localModel, report: latency.decider)
        let pilot = LiveTaskPilot(
            contact: contact, judge: LiveTaskPilot.judge(decider), orderJudge: LiveTaskPilot.orderJudge(decider),
            mode: { setup.current.confirmation })
        let speechModels = LiveSpeechModels(chosen: setup.current.speechModel)
        let hearing = LiveHearing(mode: setup.current.listening, speech: speechModels)
        let voice = LiveVoice(
            key: keys.voice, choice: { setup.current.voice }, report: { contact.report($0) })
        Task {
            for await piece in voice.playedAudio() {
                await hearing.played(
                    OwnSound(samples: piece.samples, sampleRate: piece.sampleRate, hostTime: piece.hostTime))
            }
        }
        return Parts(
            settings: settings, secrets: secrets,
            hearing: PatientHearing(hearing: hearing) {
                AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
            },
            enrollment: hearing, voice: voice, voices: voice, voiceLevels: VoiceLevel.levels(of: voice.playedAudio()),
            decider: decider, localModel: localModel, speechModels: speechModels, pilot: pilot,
            emergencyStops: pilot.stopsOnceTrusted,
            route: { try models.route(for: $0) }, endModels: { await models.stop() },
            services: LiveSetup(models: models),
            permissions: SystemPermissionSource(requestSystemAudio: SystemAudioAccess.request))
    }
}

extension LiveTaskPilot {
    /// Watching the keys of other apps needs the Accessibility permission. Trying it earlier would make macOS ask for
    /// it before onboarding has explained why, and would not be tried again later.
    @Sendable func stopsOnceTrusted() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                while !AXIsProcessTrusted() {
                    guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                }
                for await _ in emergencyStops() { continuation.yield() }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
