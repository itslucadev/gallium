import AppKit
import Core
import Models
import SwiftUI

struct PrivacyPage: View {
    let setup: SetupModel
    let permissions: PermissionModel
    var relaunch: @MainActor () -> Void = { PermissionModel.relaunch() }
    var isDataOpen = false

    var body: some View {
        Form {
            Section {
                ForEach(Permission.allCases, id: \.self) { permission in
                    PermissionSettingsRow(
                        permission: permission, status: permissions.statuses[permission] ?? .missing,
                        isRequested: permissions.requested == permission,
                        request: { permissions.request(permission, from: $0) }, relaunch: relaunch)
                }
            } header: {
                Text(ui: "settings.permissions")
            }
            Section {
                ForEach(DataFlow.all(setup)) { DataFlowRow(flow: $0, isOpen: isDataOpen) }
            } header: {
                Text(ui: "settings.data")
            }
        }
    }
}

private struct PermissionSettingsRow: View {
    let permission: Permission
    let status: PermissionStatus
    let isRequested: Bool
    /// Gets the place of the button on the screen.
    let request: (CGRect?) -> Void
    let relaunch: () -> Void
    @State private var button = ButtonPlace()

    var body: some View {
        LabeledContent {
            switch status {
            case .granted: StatusLabel(text: .ui("permission.granted"), isGood: true)
            case .unknown: Text(ui: "permission.later")
            case .missing:
                Button {
                    request(button.frame)
                } label: {
                    Text(ui: isRequested ? "settings.permission.again" : "settings.permission.grant")
                }
                .background(ButtonPlaceReader(place: button))
                .accessibilityLabel(Text(ui: "permission.grant.label \(permission.title.string)"))
            }
        } label: {
            VStack(alignment: .leading, spacing: Space.hair) {
                RowLabel(title: permission.title, note: permission.shortReason)
                if isRequested, permission == .screenRecording {
                    Button(action: relaunch) { Text(ui: "permission.relaunch") }
                        .buttonStyle(.link)
                        .font(.subheadline)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("permission.\(permission.rawValue)")
    }
}

extension Permission {
    /// What Gallium needs it for, in a few words. Onboarding says more.
    fileprivate var shortReason: LocalizedStringResource {
        switch self {
        case .accessibility: .ui("settings.permission.accessibility")
        case .screenRecording: .ui("settings.permission.screenRecording")
        case .microphone: .ui("settings.permission.microphone")
        case .systemAudio: .ui("settings.permission.systemAudio")
        }
    }
}

/// Where the button is on the screen, so that the helper panel can fly from it to System Settings.
@MainActor
private final class ButtonPlace {
    weak var view: NSView?

    var frame: CGRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

private struct ButtonPlaceReader: NSViewRepresentable {
    let place: ButtonPlace

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { place.view = view }
}

/// Which data goes to whom, in the words of onboarding.
struct DataFlow: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let recipient: LocalizedStringResource
    let text: LocalizedStringResource

    @MainActor
    static func all(_ setup: SetupModel) -> [DataFlow] {
        let isQuick = setup.savedKeys.contains(.openRouter)
        let isRemoteVoice = setup.voiceProvider == .elevenLabs
        return [
            DataFlow(
                id: "kept", title: .ui("data.kept"), recipient: .ui("data.here"), text: .ui("data.kept.text")),
            DataFlow(
                id: "requests", title: .ui("data.requests"),
                recipient: setup.provider.map(\.recipient) ?? .ui("data.nobody"),
                text: setup.provider?.dataUse ?? .ui("data.model.none")),
            DataFlow(
                id: "quick", title: .ui("keys.decision.title"), recipient: isQuick ? "TypeSafe" : .ui("switch.off"),
                text: isQuick ? .ui("data.decision.text") : .ui("data.decision.none")),
            DataFlow(
                id: "voice", title: .ui("data.voice.title"), recipient: isRemoteVoice ? "ElevenLabs" : .ui("data.here"),
                text: isRemoteVoice ? .ui("data.voice.text") : .ui("data.voice.none")),
        ]
    }
}

extension ModelProvider {
    /// The company that gets requests and screenshots.
    fileprivate var recipient: LocalizedStringResource {
        switch id {
        case Self.claudeCode.id: "Anthropic"
        case Self.codex.id: "OpenAI"
        case Self.antigravity.id: "Google"
        case Self.custom.id: .ui("data.ownAddress")
        default: title
        }
    }
}

/// Who gets the data at a glance, the exact words after a click.
private struct DataFlowRow: View {
    let flow: DataFlow
    @State var isOpen: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            NoteRow(text: flow.text).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack {
                Text(resource: flow.title)
                Spacer()
                Text(resource: flow.recipient).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("data.\(flow.id)")
    }
}
