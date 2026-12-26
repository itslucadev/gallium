import Foundation

public enum SpeechEvent: Sendable, Equatable {
    /// The first sound is audible.
    case started
    /// This sentence was spoken to its end; after an interruption these are what the user heard.
    case spoke(String)
}

/// Speaks streamed text sentence by sentence.
public protocol SpeechOutput: Sendable {
    /// Something will probably be said in this language soon, so that its first sound comes sooner. Says nothing, costs
    /// nothing and can be called without waiting for it.
    func prepare(language: Locale.Language?) async
    /// Speaks while the text is still arriving. Ends when all is spoken or after `stop()`; throws a `Problem`.
    func speak(
        _ text: AsyncStream<String>, language: Locale.Language?
    ) -> AsyncThrowingStream<SpeechEvent, any Error>
    /// Someone may be speaking to Gallium: silent at once, and with `false` it goes on with the last words. Counts for
    /// everything that is spoken meanwhile.
    func hold(_ isHeld: Bool)
    /// Silent at once; what was not spoken yet is dropped.
    func stop() async
}

extension SpeechOutput {
    public func prepare(language: Locale.Language?) async {}
    public func hold(_ isHeld: Bool) {}
}
