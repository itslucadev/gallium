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

    public init(id: UUID = UUID(), text: String, language: Locale.Language? = nil, isFinal: Bool) {
        self.id = id
        self.text = text
        self.language = language
        self.isFinal = isFinal
    }
}

public enum HearingEvent: Sendable, Equatable {
    /// Models are downloading, from 0 to 1.
    case preparing(progress: Double)
    /// The microphone is open.
    case ready
    /// The user began to speak; comes before any text, so that an answer can stop at once.
    case speechStarted
    case utterance(Utterance)
    /// Speech ended without a final utterance.
    case speechDiscarded
}

/// Listens to the microphone and delivers utterances.
public protocol UtteranceSource: Sendable {
    /// Opens the microphone. Ends after `stop()`, throws a `Problem` when hearing fails.
    func start() -> AsyncThrowingStream<HearingEvent, any Error>
    /// Releases the microphone completely before it returns.
    func stop() async
}
