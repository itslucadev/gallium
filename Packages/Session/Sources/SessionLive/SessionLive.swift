import Core
import Decider
import Foundation
import Hearing
import Models
import Pilot
import Store
import Voice

/// The main model the user chose.
public struct MainModel: Sendable {
    public let route: ModelRoute
    /// The provider's name for the model; nil for its default.
    public let name: String?

    public init(route: ModelRoute, name: String? = nil) {
        self.route = route
        self.name = name
    }
}

/// Everything the session connects.
public struct SessionParts: Sendable {
    let hearing: any ListeningControl
    let decider: any DecisionModel
    let pilot: any TaskPilot
    let voice: any SpeechOutput
    let settings: any SettingsStore
    let contact: SessionContact
    let emergencyStops: @Sendable () -> AsyncStream<Void>
    let mainModel: @Sendable () async throws -> MainModel

    /// - Parameters:
    ///   - contact: The same one the pilot asks the user through.
    ///   - emergencyStops: An element whenever the user pulls the brake, whatever is running. Followed from `start()`.
    ///   - mainModel: Asked for every request, so that a changed choice counts at once. Throws a `Problem` without one.
    public init(
        hearing: any ListeningControl, decider: any DecisionModel, pilot: any TaskPilot, voice: any SpeechOutput,
        settings: any SettingsStore, contact: SessionContact,
        emergencyStops: @escaping @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
        mainModel: @escaping @Sendable () async throws -> MainModel
    ) {
        self.hearing = hearing
        self.decider = decider
        self.pilot = pilot
        self.voice = voice
        self.settings = settings
        self.contact = contact
        self.emergencyStops = emergencyStops
        self.mainModel = mainModel
    }
}
