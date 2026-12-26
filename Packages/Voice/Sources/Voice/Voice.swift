import Foundation

public enum SpeechEvent: Sendable, Equatable {
    /// The first sound is audible.
    case started
    /// This sentence was spoken to its end; after an interruption these are what the user heard.
    case spoke(String)
}

/// Speaks streamed text sentence by sentence.
public protocol SpeechOutput: Sendable {
    /// Speaks while the text is still arriving. Ends when all is spoken or after `stop()`; throws a `Problem`.
    func speak(
        _ text: AsyncStream<String>, language: Locale.Language?
    ) -> AsyncThrowingStream<SpeechEvent, any Error>
    /// Silent at once; what was not spoken yet is dropped.
    func stop() async
}
