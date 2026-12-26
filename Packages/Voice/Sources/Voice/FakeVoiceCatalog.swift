import Foundation

/// Voices for tests and previews: a fixed list, and previews without sound.
public struct FakeVoiceCatalog: VoiceCatalog {
    private let list: [SpokenVoice]

    public init(
        _ voices: [SpokenVoice] = [
            SpokenVoice(id: .preselected, name: "River", languages: [Locale.Language(identifier: "en")]),
            SpokenVoice(id: .system(id: "anna"), name: "Anna", languages: [Locale.Language(identifier: "de-DE")]),
        ]
    ) {
        list = voices
    }

    public func voices(from provider: VoiceProvider) async throws -> [SpokenVoice] {
        list.filter { $0.id.provider == provider }
    }

    public func preview(
        _ voice: SpokenVoice, in language: Locale.Language
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.started)
            continuation.yield(.spoke(voice.name))
            continuation.finish()
        }
    }
}
