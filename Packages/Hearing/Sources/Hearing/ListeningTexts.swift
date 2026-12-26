import Foundation

extension ListeningPause {
    /// Shown in the pill.
    public var text: LocalizedStringResource {
        switch self {
        case .call: .hearing("pause.call")
        case .dictation: .hearing("pause.dictation")
        case .noMicrophone: .hearing("pause.noMicrophone")
        case .asleep: .hearing("pause.asleep")
        }
    }
}

extension EchoHandling {
    /// What a missing access means for the user; nil when there is nothing to explain.
    public var explanation: LocalizedStringResource? {
        self == .noSystemAudio ? .hearing("echo.noSystemAudio") : nil
    }
}

extension VoiceIDState {
    /// Shown in Settings.
    public var text: LocalizedStringResource {
        switch self {
        case .everyVoice: .hearing("voiceID.everyVoice")
        case .enrolled: .hearing("voiceID.enrolled")
        case .enrolledElsewhere: .hearing("voiceID.enrolledElsewhere")
        }
    }
}

extension LocalizedStringResource {
    static func hearing(_ key: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(key, bundle: .atURL(Bundle.module.bundleURL))
    }
}
