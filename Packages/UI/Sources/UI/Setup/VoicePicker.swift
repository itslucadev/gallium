import Foundation
import SwiftUI
import Voice

/// The voices to choose from, each with a preview.
struct VoicePicker: View {
    let model: SetupModel
    var height: CGFloat = 196
    @State private var language = InterfaceLanguage.language.languageCode == .german ? "de" : "en"

    var body: some View {
        let provider = model.voiceProvider
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Space.medium) {
                if model.savedKeys.contains(.elevenLabs) {
                    Picker(
                        selection: Binding {
                            provider
                        } set: {
                            use($0)
                        }
                    ) {
                        Text(verbatim: "ElevenLabs").tag(VoiceProvider.elevenLabs)
                        Text(ui: "voice.system").tag(VoiceProvider.system)
                    } label: {
                        Text(ui: "voice.provider")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer(minLength: 0)
                Picker(selection: $language) {
                    Text(verbatim: "Deutsch").tag("de")
                    Text(verbatim: "English").tag("en")
                } label: {
                    Text(ui: "voice.previewLanguage")
                }
                .fixedSize()
            }
            .font(.system(size: 12))
            list(provider).frame(height: height).group()
            if let problem = model.previewProblem { CheckLine(check: .failed(problem)) }
        }
        .task(id: provider) { await model.loadVoices(from: provider) }
        .onDisappear { model.stopPreview() }
    }

    @ViewBuilder private func list(_ provider: VoiceProvider) -> some View {
        switch model.voices[provider] {
        case .loaded(let voices):
            ScrollView {
                LazyVStack(spacing: 2) {
                    if provider == .system { row(.system(id: nil), name: automatic, voice: nil) }
                    ForEach(sorted(voices)) { voice in row(voice.id, name: Text(verbatim: voice.name), voice: voice) }
                }
                .padding(Space.small)
            }
        case .failed(let reason):
            VStack(spacing: Space.medium) {
                CheckLine(check: .failed(reason))
                Button {
                    Task { await model.loadVoices(from: provider) }
                } label: {
                    Text(ui: "next.retry")
                }
                .buttonStyle(.quiet)
            }
            .padding(Space.large).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loading, nil: ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var automatic: Text { Text(ui: "voice.automatic") }

    private func row(_ id: VoiceChoice, name: Text, voice: SpokenVoice?) -> some View {
        HStack(spacing: Space.hair) {
            ChoiceRow(isChosen: chosen == id) {
                model.choose(id)
            } content: {
                name.font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: Space.small)
            }
            if let voice {
                let isPlaying = model.previewed == id
                SymbolButton(
                    symbol: isPlaying ? "stop.fill" : "play.fill",
                    label: isPlaying ? .ui("voice.stop") : .ui("voice.preview \(voice.name)")
                ) { model.preview(voice, in: Locale.Language(identifier: language)) }
            }
        }
    }

    private var chosen: VoiceChoice {
        // Until ElevenLabs has a key, the voice of macOS speaks whatever is chosen.
        model.voiceProvider == model.choices.voice.provider ? model.choices.voice : .system(id: nil)
    }

    /// Voices for the preview language first.
    private func sorted(_ voices: [SpokenVoice]) -> [SpokenVoice] {
        func fits(_ voice: SpokenVoice) -> Bool {
            voice.languages.contains { $0.languageCode?.identifier == language }
        }
        return voices.filter(fits) + voices.filter { !fits($0) }
    }

    private func use(_ provider: VoiceProvider) {
        guard provider != model.choices.voice.provider else { return }
        model.choose(provider == .elevenLabs ? .preselected : .system(id: nil))
    }
}
