import Foundation

/// A card about speech that Gallium heard but did not take. It never holds what was said. See ADR 0007.
public struct SpeechNotice: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable, CaseIterable {
        /// It was judged as meant for somebody else, but there are signs that Gallium was meant.
        /// `SessionCommand.claimSpeech` takes it as a request after all.
        case wasGalliumMeant
        /// Without a key for the decision model nobody can tell whether Gallium is meant, so free speech is ignored.
        case noKey
        /// The same, because the decision model cannot be reached. Goes away by itself.
        case unreachable
        /// The voice is often not recognized, and a new voiceprint would help.
        case teachVoice
    }

    public let id: UUID
    public let kind: Kind

    public init(id: UUID = UUID(), _ kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

/// Why a voice was not certain enough for a yes or an answer.
public enum VoiceDoubt: Sendable, Equatable, CaseIterable {
    /// Too little speech to tell.
    case tooShort
    /// Long enough, but not recognized as the user's voice.
    case unknown
}
