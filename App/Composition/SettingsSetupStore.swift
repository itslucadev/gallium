import Core
import Hearing
import Models
import Store
import UI
import Voice

/// Keeps what the user chose while setting up in the app settings, so that there is one place for everything.
final class SettingsSetupStore: SetupStore {
    private let settings: any SettingsStore

    init(_ settings: any SettingsStore) {
        self.settings = settings
    }

    var current: SetupChoices { SetupChoices(settings.current) }

    /// The chosen main model, or the default until the user chose one.
    var model: ModelChoice { current.model ?? ModelChoice() }

    func update(_ change: @Sendable (inout SetupChoices) -> Void) {
        settings.update { settings in
            let old = SetupChoices(settings)
            var choices = old
            change(&choices)
            // Values of a newer version, which read as defaults here, stay as long as nobody changes them.
            if choices != old { settings.adopt(choices, insteadOf: old) }
        }
    }

    func changes() -> AsyncStream<SetupChoices> {
        let changes = settings.changes()
        return AsyncStream { continuation in
            let task = Task {
                var last: SetupChoices?
                for await settings in changes {
                    let choices = SetupChoices(settings)
                    if choices != last { continuation.yield(choices) }
                    last = choices
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension SetupChoices {
    init(_ settings: AppSettings) {
        self.init()
        customAddress = settings.customAddress
        if let provider = settings.provider {
            let address = provider == ModelProvider.custom.id ? settings.customAddress : nil
            model = ModelChoice(provider: provider, model: settings.model, address: address)
        }
        voice = settings.voice.flatMap(VoiceChoice.init) ?? voice
        listening = settings.listening.flatMap(ListeningMode.init) ?? listening
        confirmation = settings.confirmation.flatMap(ConfirmationMode.init) ?? confirmation
        usesLocalModel = settings.usesLocalModel
        speechModel = settings.speechModel
        isOnboardingFinished = settings.isOnboardingFinished
        onboardingStep = settings.onboardingStep
        grantedPermissions = settings.grantedPermissions
    }
}

extension AppSettings {
    fileprivate mutating func adopt(_ new: SetupChoices, insteadOf old: SetupChoices) {
        provider = new.model?.provider
        model = new.model?.model
        customAddress = new.customAddress
        if new.voice != old.voice { voice = new.voice.rawValue }
        if new.listening != old.listening { listening = new.listening.rawValue }
        if new.confirmation != old.confirmation { confirmation = new.confirmation.rawValue }
        usesLocalModel = new.usesLocalModel
        speechModel = new.speechModel
        isOnboardingFinished = new.isOnboardingFinished
        onboardingStep = new.onboardingStep
        grantedPermissions = new.grantedPermissions
    }
}
