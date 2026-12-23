import Foundation

/// Who makes the sound.
public enum VoiceProvider: String, Sendable, Codable, CaseIterable {
    case elevenLabs, system
}

/// The voice the user picked. Saved as one string, so that settings need no knowledge of voices.
public enum VoiceChoice: Sendable, Hashable, Codable, RawRepresentable {
    case elevenLabs(id: String)
    /// Nil picks the best installed voice for the language of the answer.
    case system(id: String?)

    /// River, until the user chooses.
    public static let preselected = VoiceChoice.elevenLabs(id: "SAz9YHcvj6GT2YYXdXww")

    public var provider: VoiceProvider {
        switch self {
        case .elevenLabs: .elevenLabs
        case .system: .system
        }
    }

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first.flatMap(VoiceProvider.init), parts.dropFirst().first) {
        case (.elevenLabs, let id?): self = .elevenLabs(id: id)
        case (.system, let id): self = .system(id: id)
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .elevenLabs(let id): "elevenLabs:\(id)"
        case .system(let id?): "system:\(id)"
        case .system(nil): "system"
        }
    }
}

/// A voice for the picker in Settings and onboarding.
public struct SpokenVoice: Sendable, Equatable, Identifiable {
    public let id: VoiceChoice
    /// As its provider calls it, for example "River - Relaxed, Neutral, Informative".
    public let name: String
    /// Languages it was made for. ElevenLabs voices speak the others too.
    public let languages: [Locale.Language]
    /// Recorded samples by language code, for example "en".
    public let samples: [String: URL]

    public init(id: VoiceChoice, name: String, languages: [Locale.Language] = [], samples: [String: URL] = [:]) {
        self.id = id
        self.name = name
        self.languages = languages
        self.samples = samples
    }
}

/// The voices the user can choose from.
public protocol VoiceCatalog: Sendable {
    /// The voices in the user's ElevenLabs account, or those installed on this Mac. Throws a `Problem`.
    func voices(from provider: VoiceProvider) async throws -> [SpokenVoice]
    /// Lets the user hear a voice in this language, instead of whatever is being spoken. Ends like `speak`, also after
    /// `stop()`. Never falls back to another voice: throws a `Problem` instead.
    func preview(_ voice: SpokenVoice, in language: Locale.Language) -> AsyncThrowingStream<SpeechEvent, any Error>
}
