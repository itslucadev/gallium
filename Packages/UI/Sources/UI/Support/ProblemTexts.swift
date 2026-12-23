import Core
import Foundation
import Session

extension Problem {
    /// A few words for the pill.
    var title: LocalizedStringResource {
        switch self {
        case .invalidKey: .ui("problem.invalidKey.title")
        case .notSignedIn: .ui("problem.notSignedIn.title")
        case .usageLimit: .ui("problem.usageLimit.title")
        case .offline: .ui("problem.offline.title")
        case .unavailable: .ui("problem.unavailable.title")
        case .permissionMissing: .ui("problem.permissionMissing.title")
        case .stuck: .ui("problem.stuck.title")
        case .unexpected: .ui("problem.unexpected.title")
        }
    }

    /// What happened and what helps. The detail of an unexpected problem is for logs only.
    var message: LocalizedStringResource {
        switch self {
        case .invalidKey(let service): .ui("problem.invalidKey.message \(Self.name(of: service))")
        case .notSignedIn(let service): .ui("problem.notSignedIn.message \(Self.name(of: service))")
        case .usageLimit(let service): .ui("problem.usageLimit.message \(Self.name(of: service))")
        case .offline: .ui("problem.offline.message")
        case .unavailable(let service): .ui("problem.unavailable.message \(Self.name(of: service))")
        case .permissionMissing(let permission): .ui("problem.permissionMissing.message \(permission.title.string)")
        case .stuck: .ui("problem.stuck.message")
        case .unexpected: .ui("problem.unexpected.message")
        }
    }

    private static func name(of service: String) -> String {
        service == "microphone" ? Permission.microphone.title.string : service
    }
}

extension NextStep {
    /// The label of the button that does it; nil if there is nothing to press.
    var label: LocalizedStringResource? {
        switch self {
        case .enterKey: .ui("next.enterKey")
        case .signIn: .ui("next.signIn")
        case .changeProvider: .ui("next.changeProvider")
        case .checkNetwork, .retry: .ui("next.retry")
        case .grant: .ui("next.grant")
        case .help: nil
        }
    }
}

extension Permission {
    /// As System Settings calls it.
    var title: LocalizedStringResource {
        switch self {
        case .accessibility: .ui("permission.accessibility.title")
        case .screenRecording: .ui("permission.screenRecording.title")
        case .microphone: .ui("permission.microphone.title")
        case .systemAudio: .ui("permission.systemAudio.title")
        }
    }

    /// What Gallium needs it for, in one sentence.
    var reason: LocalizedStringResource {
        switch self {
        case .accessibility: .ui("permission.accessibility.reason")
        case .screenRecording: .ui("permission.screenRecording.reason")
        case .microphone: .ui("permission.microphone.reason")
        case .systemAudio: .ui("permission.systemAudio.reason")
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: "cursorarrow.rays"
        case .screenRecording: "macwindow"
        case .microphone: "mic"
        case .systemAudio: "speaker.wave.2"
        }
    }
}
