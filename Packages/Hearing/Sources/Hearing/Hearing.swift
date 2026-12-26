import Core
import Foundation

/// Something a person near the microphone said, already past voice detection and echo cancellation. Whose voice it was
/// is only told in `voice`; whoever receives it decides what that voice may do.
public struct Utterance: Sendable, Equatable, Identifiable {
    /// Stays the same from the first partial to the final text.
    public let id: UUID
    public let text: String
    /// Nil while the language is unknown.
    public let language: Locale.Language?
    /// False for a partial transcript that may still change.
    public let isFinal: Bool
    /// The speaker has just paused after these words. If nothing follows, the final text is the same.
    public let isPause: Bool
    /// When the first word began. Nil if the source does not measure it.
    public let began: ContinuousClock.Instant?
    /// When the last word ended; for a partial, how far it was heard.
    public let ended: ContinuousClock.Instant?
    public let voice: VoiceMatch

    public init(
        id: UUID = UUID(), text: String, language: Locale.Language? = nil, isFinal: Bool, isPause: Bool = false,
        began: ContinuousClock.Instant? = nil, ended: ContinuousClock.Instant? = nil, voice: VoiceMatch = .notChecked
    ) {
        self.id = id
        self.text = text
        self.language = language
        self.isFinal = isFinal
        self.isPause = isPause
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
    /// Someone else, or the user when voice ID is wrong.
    case rejected
    /// Nobody can tell: under half a second of speech, or longer speech that is neither close to the enrolled voice nor
    /// far from it. The name is from when only the length decided.
    case tooShort
}

public enum HearingEvent: Sendable, Equatable {
    /// Models are downloading, from 0 to 1.
    case preparing(progress: Double)
    /// Gallium can hear: the microphone is open or, in the mode `whileKeyHeld`, opens with the key.
    case ready
    /// Someone began to speak; comes before any text, so that an answer can stop at once.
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
