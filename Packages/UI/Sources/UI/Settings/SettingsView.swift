import Core
import Hearing
import Models
import Session
import SwiftUI
import Voice

public enum SettingsSection: String, CaseIterable, Sendable, Identifiable {
    case general, model, voice, listening, permissions, privacy

    public var id: String { rawValue }

    /// Where the key of a service is entered.
    static func holding(_ service: String) -> SettingsSection { service == "ElevenLabs" ? .voice : .model }

    var title: LocalizedStringResource {
        switch self {
        case .general: .ui("settings.general")
        case .model: .ui("settings.model")
        case .voice: .ui("settings.voice")
        case .listening: .ui("settings.listening")
        case .permissions: .ui("settings.permissions")
        case .privacy: .ui("settings.privacy")
        }
    }

    var symbol: String {
        switch self {
        case .general: "switch.2"
        case .model: "sparkles"
        case .voice: "speaker.wave.2"
        case .listening: "waveform"
        case .permissions: "lock.open"
        case .privacy: "hand.raised"
        }
    }
}

/// Which section is open; shared with the cards that lead here.
@MainActor
@Observable
final class SettingsPlace {
    var section: SettingsSection = .general
}

/// Everything the user can change, built from the same parts as onboarding.
struct SettingsView: View {
    static let size = CGSize(width: 760, height: 560)

    @Bindable var place: SettingsPlace
    let session: SessionModel
    let setup: SetupModel
    let permissions: PermissionModel
    let enrollment: EnrollmentModel
    let hotkeys: HotkeyCenter
    /// Nil when this build does not look for updates.
    var checksForUpdates: Binding<Bool>?
    var startOnboarding: () -> Void = {}

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: Space.wide) {
                    Text(resource: place.section.title)
                        .font(.system(size: 22, weight: .semibold))
                        .tracking(-0.2)
                        .accessibilityAddTraits(.isHeader)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 36)
                .padding(.bottom, 28)
                .id(place.section)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.allCases) { section in
                SidebarRow(section: section, isOpen: place.section == section) { place.section = section }
            }
            Spacer()
            Button(action: startOnboarding) { Text(ui: "settings.onboarding") }.buttonStyle(.quiet)
        }
        .padding(.horizontal, 10)
        .padding(.top, 52)
        .padding(.bottom, Space.large)
        .frame(width: 200, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Color.amber.opacity(0.08))
        .overlay(alignment: .trailing) { Rectangle().fill(.primary.opacity(0.07)).frame(width: 1) }
    }

    @ViewBuilder private var content: some View {
        switch place.section {
        case .general:
            SettingsGroup(title: .ui("settings.switches")) {
                SettingsToggle(
                    title: .ui("switch.microphone"), text: .ui("settings.microphone.text"),
                    isOn: Binding {
                        !session.snapshot.switches.micOff
                    } set: {
                        session.send(.micOff(!$0))
                    }
                )
                .accessibilityIdentifier("settings.microphone")
                SettingsDivider()
                SettingsToggle(
                    title: .ui("switch.voice"), text: .ui("settings.voice.text"),
                    isOn: Binding {
                        !session.snapshot.switches.voiceOff
                    } set: {
                        session.send(.voiceOff(!$0))
                    }
                )
                .accessibilityIdentifier("settings.voice")
            }
            SettingsBlock(title: .ui("settings.confirmation"), text: .ui("settings.confirmation.text")) {
                VStack(spacing: 2) {
                    ForEach(ConfirmationMode.allCases, id: \.self) { mode in
                        choice(isChosen: setup.choices.confirmation == mode, mode.title, note: mode.note) {
                            setup.change { $0.confirmation = mode }
                        }
                        .accessibilityIdentifier("settings.confirmation.\(mode.rawValue)")
                    }
                }
                .padding(Space.small)
                .group()
            }
            SettingsGroup(title: .ui("settings.hotkeys"), footer: .ui("settings.hotkeys.footer")) {
                ForEach(HotkeyAction.configurable, id: \.self) { action in
                    HotkeyRow(center: hotkeys, action: action)
                    if action != HotkeyAction.configurable.last { SettingsDivider() }
                }
            }
            if let checksForUpdates {
                SettingsGroup(title: .ui("settings.updates")) {
                    SettingsToggle(
                        title: .ui("settings.updates.automatic"), text: .ui("settings.updates.text"),
                        isOn: checksForUpdates
                    )
                    .accessibilityIdentifier("settings.updates")
                }
            }
        case .model:
            ModelPicker(model: setup)
            SettingsGroup(title: .ui("settings.cost"), footer: .ui("settings.cost.footer")) {
                SettingsLine(title: .ui("settings.cost.session")) {
                    Text(verbatim: SessionCostText.text(session.snapshot.usage, billing: billing))
                        .monospacedDigit()
                        .accessibilityIdentifier("settings.cost")
                }
            }
            if setup.provider?.id != ModelProvider.openRouter.id {
                SettingsBlock(title: .ui("keys.decision.title"), text: .ui("keys.decision.text")) {
                    KeyField(model: setup, name: .openRouter, prompt: .ui("key.prompt \("OpenRouter")"))
                }
            }
        case .voice:
            SettingsBlock(title: .ui("keys.voice.title"), text: .ui("keys.voice.text")) {
                KeyField(model: setup, name: .elevenLabs, prompt: .ui("key.prompt \("ElevenLabs")"))
            }
            SettingsBlock(title: .ui("settings.voices"), text: nil) { VoicePicker(model: setup, height: 236) }
        case .listening:
            SettingsBlock(title: .ui("settings.mode"), text: nil) {
                VStack(spacing: 2) {
                    mode(.always, .ui("mode.always"), note: .ui("mode.always.note"))
                    mode(.whileKeyHeld, .ui("mode.key \(hotkeys.name(of: .talk))"))
                }
                .padding(Space.small)
                .group()
            }
            SettingsBlock(
                title: .ui("settings.voiceID"),
                text: enrollment.microphones.isEmpty ? VoiceIDState.everyVoice.text : VoiceIDState.enrolled.text
            ) { EnrollmentView(model: enrollment, session: session) }
        case .permissions: PermissionList(model: permissions)
        case .privacy: DataUse(model: setup)
        }
    }

    private var billing: Billing? {
        if case .ready(let billing) = setup.modelCheck { billing } else { nil }
    }

    private func mode(
        _ mode: ListeningMode, _ title: LocalizedStringResource, note: LocalizedStringResource? = nil
    ) -> some View {
        choice(isChosen: setup.choices.listening == mode, title, note: note) {
            setup.change { $0.listening = mode }
        }
    }

    private func choice(
        isChosen: Bool, _ title: LocalizedStringResource, note: LocalizedStringResource?, choose: @escaping () -> Void
    ) -> some View {
        ChoiceRow(isChosen: isChosen, action: choose) {
            VStack(alignment: .leading, spacing: 2) {
                Text(resource: title).font(.system(size: 13, weight: .medium))
                if let note { Text(resource: note).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            .padding(.vertical, note == nil ? 0 : 7)
            Spacer(minLength: 0)
        }
    }
}

extension ConfirmationMode {
    var title: LocalizedStringResource {
        switch self {
        case .ask: .ui("confirmation.ask")
        case .auto: .ui("confirmation.auto")
        case .full: .ui("confirmation.full")
        }
    }

    var note: LocalizedStringResource {
        switch self {
        case .ask: .ui("confirmation.ask.note")
        case .auto: .ui("confirmation.auto.note")
        case .full: .ui("confirmation.full.note")
        }
    }
}

/// Roughly what the session cost, never more exact than what is known.
enum SessionCostText {
    static func text(_ usage: Usage, billing: Billing?) -> String {
        let tokens = usage.inputTokens + usage.outputTokens
        guard tokens > 0 else { return LocalizedStringResource.ui("cost.nothing").string }
        let count = tokens.formatted(.number.locale(InterfaceLanguage.locale))
        if billing == .free { return LocalizedStringResource.ui("cost.free \(count)").string }
        guard let cost = usage.costInUSD else { return LocalizedStringResource.ui("cost.unknown \(count)").string }
        let digits = cost < Decimal(string: "0.1")! ? 4 : 2
        let price = cost.formatted(
            .currency(code: "USD").precision(.fractionLength(digits)).locale(InterfaceLanguage.locale))
        return billing == .plan
            ? LocalizedStringResource.ui("cost.plan \(count) \(price)").string
            : LocalizedStringResource.ui("cost.metered \(count) \(price)").string
    }
}

private struct SidebarRow: View {
    let section: SettingsSection
    let isOpen: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOpen ? Color.amberInk : .secondary)
                    .frame(width: 20)
                Text(resource: section.title).font(.system(size: 13, weight: isOpen ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.small)
            .frame(height: 32)
            .background(
                isOpen ? Color.amber.opacity(0.18) : .primary.opacity(isHovered ? 0.05 : 0),
                in: .rect(cornerRadius: 8, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.touch, value: isHovered)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityIdentifier("settings.\(section.rawValue)")
    }
}
