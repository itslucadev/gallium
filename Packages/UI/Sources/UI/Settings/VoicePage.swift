import Foundation
import Session
import SwiftUI
import Voice

struct VoicePage: View {
    let session: SessionModel
    let setup: SetupModel
    let hotkeys: HotkeyCenter

    /// The chosen one, also while its key is missing and a voice of macOS speaks.
    private var provider: VoiceProvider { setup.choices.voice.provider }
    private var needsKey: Bool { provider == .elevenLabs && !setup.savedKeys.contains(.elevenLabs) }

    var body: some View {
        Form {
            Section {
                SettingsToggle(
                    title: .ui("settings.speak"), note: .ui("settings.voice.text"),
                    isOn: Binding {
                        !session.snapshot.switches.voiceOff
                    } set: {
                        session.send(.voiceOff(!$0))
                    }
                )
                .accessibilityIdentifier("settings.voice.on")
                ShortcutRow(center: hotkeys, action: .voiceOff, title: .ui("hotkey.title"))
            } header: {
                Text(ui: "settings.speak.header")
            }
            Section {
                Picker(selection: Binding(get: { provider }, set: use)) {
                    Text(verbatim: "ElevenLabs").tag(VoiceProvider.elevenLabs)
                    Text(verbatim: "macOS").tag(VoiceProvider.system)
                } label: {
                    Text(ui: "voice.provider")
                }
                .accessibilityIdentifier("voice.provider")
                if provider == .elevenLabs {
                    KeyRow(setup: setup, name: .elevenLabs, title: .ui("settings.key \("ElevenLabs")"))
                }
                if needsKey { NoteRow(text: .ui("voice.key.missing")) } else { voices }
            } header: {
                Text(ui: "settings.voice")
            }
        }
        .task(id: needsKey ? nil : provider) { if !needsKey { await setup.loadVoices(from: provider) } }
        .onDisappear { setup.stopPreview() }
    }

    private var voices: some View {
        LabeledContent {
            switch setup.voices[provider] {
            case .loaded(let list): choice(VoiceMenu(voices: list, chosen: setup.choices.voice))
            case .failed:
                Button {
                    Task { await setup.loadVoices(from: provider) }
                } label: {
                    Text(ui: "next.retry")
                }
                .accessibilityIdentifier("voice.retry")
            case .loading, nil: WaitingLabel(text: .ui("voice.loading"))
            }
        } label: {
            RowLabel(title: .ui("settings.voice"), problem: problem)
        }
    }

    private var problem: LocalizedStringResource? {
        if case .failed(let reason) = setup.voices[provider] { reason } else { setup.previewProblem }
    }

    private func choice(_ menu: VoiceMenu) -> some View {
        HStack {
            Picker(selection: Binding(get: { menu.chosen }, set: choose)) {
                if provider == .system { Text(ui: "voice.automatic").tag(VoiceChoice.system(id: nil)) }
                if menu.isMissing {
                    // The preselected one speaks without being in the account.
                    (menu.chosen == .preselected ? Text(verbatim: "River") : Text(ui: "voice.missing")).tag(menu.chosen)
                }
                ForEach(menu.groups) { group in
                    if let title = group.title {
                        Section {
                            items(group.voices)
                        } header: {
                            Text(verbatim: title)
                        }
                    } else {
                        items(group.voices)
                    }
                }
            } label: {
                Text(ui: "settings.voice")
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("voice.choice")
            let isPlaying = setup.previewed == menu.chosen
            Button {
                if let sample = menu.sample { setup.preview(sample.voice, in: sample.language) }
            } label: {
                Label {
                    Text(ui: isPlaying ? "voice.stop" : "voice.preview \(menu.sample?.voice.name ?? "")")
                } icon: {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                }
                .labelStyle(.iconOnly)
            }
            .buttonBorderShape(.circle)
            .disabled(menu.sample == nil)
            .accessibilityIdentifier("voice.preview")
        }
    }

    private func items(_ voices: [SpokenVoice]) -> some View {
        ForEach(voices) { Text(verbatim: $0.name).tag($0.id) }
    }

    private func choose(_ voice: VoiceChoice) {
        setup.stopPreview()
        setup.choose(voice)
    }

    private func use(_ new: VoiceProvider) {
        guard new != provider else { return }
        choose(new == .elevenLabs ? .preselected : .system(id: nil))
    }
}

/// The voices of one provider as the pop-up shows them.
struct VoiceMenu {
    struct Group: Identifiable {
        let id: String
        /// The language in its own words; nil for voices that speak all of them.
        let title: String?
        let voices: [SpokenVoice]
    }

    let voices: [SpokenVoice]
    let chosen: VoiceChoice
    var language = InterfaceLanguage.language

    /// The voices of macOS by language, the one of the interface first.
    var groups: [Group] {
        guard chosen.provider == .system else { return [Group(id: "", title: nil, voices: voices)] }
        let own = language.languageCode?.identifier
        return Dictionary(grouping: voices) { $0.languages.first?.languageCode?.identifier ?? "" }
            .map { code, voices in
                let name = Locale(identifier: code).localizedString(forLanguageCode: code)
                return Group(id: code, title: (name ?? code).localizedCapitalized, voices: voices)
            }
            .sorted { ($0.id == own ? 0 : 1, $0.title ?? "") < ($1.id == own ? 0 : 1, $1.title ?? "") }
    }

    /// Chosen, but not in the list: not in this account, or no longer installed.
    var isMissing: Bool { chosen != .system(id: nil) && !voices.contains { $0.id == chosen } }

    /// What the play button plays. A voice of macOS speaks only its own language.
    var sample: (voice: SpokenVoice, language: Locale.Language)? {
        if chosen == .system(id: nil) {
            return (SpokenVoice(id: chosen, name: LocalizedStringResource.ui("voice.automatic").string), language)
        }
        guard let voice = voices.first(where: { $0.id == chosen }) else { return nil }
        return (voice, chosen.provider == .system ? voice.languages.first ?? language : language)
    }
}
