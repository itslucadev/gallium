import Core
import Foundation

/// Something the user said, already past voice detection, echo cancellation and voice ID.
public struct Utterance: Sendable, Equatable, Identifiable {
    /// Stays the same from the first partial to the final text.
    public let id: UUID
    public let text: String
    /// Nil while the language is unknown.
    public let language: Locale.Language?
    /// False for a partial transcript that may still change.
    public let isFinal: Bool
    /// When the first word began. Nil if the source does not measure it.
    public let began: ContinuousClock.Instant?
    /// When the last word ended; for a partial, how far it was heard.
    public let ended: ContinuousClock.Instant?
    public let voice: VoiceMatch

    public init(
        id: UUID = UUID(), text: String, language: Locale.Language? = nil, isFinal: Bool,
        began: ContinuousClock.Instant? = nil, ended: ContinuousClock.Instant? = nil, voice: VoiceMatch = .notChecked
    ) {
        self.id = id
        self.text = text
        self.language = language
        self.isFinal = isFinal
        self.began = began
        self.ended = ended
        self.voice = voice
    }
}

/// Whose voice it was.
public enum VoiceMatch: String, Sendable, CaseIterable {
    /// No voice is enrolled, or the talk key was held.
    case notChecked
    case confirmed
    /// Someone else. Such speech never becomes an utterance; it only shows in `ListeningSnapshot.lastSpeech`.
    case rejected
    /// Under two seconds a voice can not be told for sure.
    case tooShort
}

public enum HearingEvent: Sendable, Equatable {
    /// Models are downloading, from 0 to 1.
    case preparing(progress: Double)
    /// Gallium can hear: the microphone is open or, in the mode `whileKeyHeld`, opens with the key.
    case ready
    /// The user began to speak; comes before any text, so that an answer can stop at once.
    case speechStarted
    case utterance(Utterance)
    /// Speech ended without a final utterance.
    case speechDiscarded
}

/// Listens to the microphone and delivers utterances.
public protocol UtteranceSource: Sendable {
    /// Gets ready and opens the microphone when it is needed. Ends after `stop()`, throws a `Problem` when hearing fails.
    func start() -> AsyncThrowingStream<HearingEvent, any Error>
    /// Releases the microphone completely before it returns.
    func stop() async
}
