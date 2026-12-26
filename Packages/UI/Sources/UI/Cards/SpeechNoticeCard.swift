import Session
import SwiftUI

/// Asks or says something about speech that Gallium heard but did not take. It never shows what was said: that may be
/// the words of somebody else. See ADR 0007.
struct SpeechNoticeCard: View {
    let notice: SpeechNotice
    /// From when on a yes counts.
    let claimFrom: Date?
    /// "Yes, I meant you." Only the user's own hand gets here.
    let claim: () -> Void
    let close: () -> Void
    let openSettings: (SettingsSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            CardHeader(symbol: notice.kind.symbol, title: notice.kind.title, message: notice.kind.message)
            if notice.kind != .unreachable {
                HStack(spacing: Space.small) {
                    Spacer(minLength: 0)
                    Button(action: close) {
                        Text(ui: notice.kind == .wasGalliumMeant ? "speech.meant.no" : "card.later")
                    }
                    .buttonStyle(.quiet)
                    .accessibilityIdentifier("speech.close")
                    step
                }
            }
        }
        .padding(Space.large)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(resource: notice.kind.title))
    }

    /// The one thing that helps.
    @ViewBuilder private var step: some View {
        switch notice.kind {
        case .wasGalliumMeant: ClaimButton(armed: claimFrom, action: claim)
        case .noKey: button("next.enterKey", opening: .holding("OpenRouter"))
        case .teachVoice: button("speech.teach.step", opening: .listening)
        case .unreachable: EmptyView()
        }
    }

    private func button(_ label: String.LocalizationValue, opening section: SettingsSection) -> some View {
        Button {
            close()
            openSettings(section)
        } label: {
            Text(ui: label)
        }
        .buttonStyle(.primary)
        .accessibilityIdentifier("speech.step")
    }
}

/// The amber yes. It starts a request, so only the user's own mouse can press it, see `DeviceButton`.
private struct ClaimButton: View {
    let armed: Date?
    let action: () -> Void
    @State private var isPressed = false
    @State private var isHovered = false

    var body: some View {
        Text(ui: "speech.meant.yes")
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(Color.onAmber)
            .padding(.horizontal, Space.large)
            .frame(height: 32)
            .background(isHovered || isPressed ? Color.amber.mix(with: .white, by: 0.14) : .amber, in: .capsule)
            .accessibilityHidden(true)
            .overlay {
                DeviceButton(
                    label: LocalizedStringResource.ui("speech.meant.yes").string,
                    help: LocalizedStringResource.ui("speech.meant.hint").string, identifier: "speech.claim",
                    armed: armed, isPressed: $isPressed, action: action)
            }
            .onHover { isHovered = $0 }
            .animation(.touch, value: isHovered)
            .animation(.touch, value: isPressed)
    }
}

extension SpeechNotice.Kind {
    var title: LocalizedStringResource {
        switch self {
        case .wasGalliumMeant: .ui("speech.meant.title")
        case .noKey: .ui("speech.key.title")
        case .unreachable: .ui("speech.unreachable.title")
        case .teachVoice: .ui("speech.teach.title")
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .wasGalliumMeant: .ui("speech.meant.message")
        case .noKey: .ui("speech.key.message")
        case .unreachable: .ui("speech.unreachable.message")
        case .teachVoice: .ui("speech.teach.message")
        }
    }

    var symbol: String {
        switch self {
        case .wasGalliumMeant: "questionmark.bubble.fill"
        case .noKey: "key.fill"
        case .unreachable: "wifi.exclamationmark"
        case .teachVoice: "person.wave.2.fill"
        }
    }
}

extension VoiceDoubt? {
    /// Why a yes did not count and what does.
    func aboutYes(talkKeys: String) -> LocalizedStringResource {
        switch self {
        case .tooShort: .ui("confirm.yesIgnored.short \(talkKeys)")
        case .unknown: .ui("confirm.yesIgnored.voice \(talkKeys)")
        case nil: .ui("confirm.yesIgnored \(talkKeys)")
        }
    }

    /// Why an answer did not count and what does. It is always the voice.
    func aboutAnswer(talkKeys: String) -> LocalizedStringResource {
        switch self {
        case .tooShort: .ui("question.ignored.short \(talkKeys)")
        case .unknown, nil: .ui("question.ignored.voice \(talkKeys)")
        }
    }
}
