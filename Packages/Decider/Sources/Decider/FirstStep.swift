import Core

/// The first thing that somebody asks for, clear before the sentence is over: "Open Safari" in "Open Safari and look
/// for flights". Always harmless and easy to undo, so it only opens an app or a website, or scrolls.
public struct FirstStep: Sendable, Equatable {
    /// Whether these words already are all there is to this step.
    public enum End: Sendable {
        /// A new part of the sentence follows.
        case certain
        /// Nothing follows so far.
        case likely
        /// Something with a longer name begins with the same words, as "Google Calendar" does.
        case open
    }

    public let call: ToolCall
    /// The words that ask for it.
    public let text: String
    /// How many words of the sentence that is, from its beginning.
    public let words: Int
    public let end: End

    public init(_ call: ToolCall, text: String, words: Int, end: End) {
        self.call = call
        self.text = text
        self.words = words
        self.end = end
    }
}
