import Foundation

/// What was wrong with a sentence. It has to be read again.
public enum EnrollmentHint: String, Sendable, CaseIterable {
    case nothingHeard, tooShort, tooQuiet, tooLoud, tooNoisy
    /// It does not sound like the sentences before.
    case anotherVoice

    /// Shown to the user.
    public var text: LocalizedStringResource {
        .hearing(String.LocalizationValue("enrollment.hint." + rawValue))
    }
}

public enum EnrollmentEvent: Sendable, Equatable {
    /// Models are downloading, from 0 to 1.
    case preparing(progress: Double)
    /// The sentences that follow are in this language. With `canSkip` the user may leave them out.
    case language(Locale.Language, canSkip: Bool)
    /// The user should read this aloud now. The count gets smaller when a language is skipped.
    case read(sentence: String, number: Int, of: Int)
    /// How the current sentence is going, whenever it changes: whether someone speaks right now, and how many words from
    /// its beginning were understood. The words are only feedback; what counts is the voice.
    case hearing(isSpeaking: Bool, words: Int)
    /// The sentence was not good enough; the same one follows again.
    case tryAgain(EnrollmentHint)
    /// The voiceprint is saved.
    case finished(Microphone)
}

/// Learns the voice of the user, one voiceprint per microphone.
public protocol VoiceEnrollment: Sendable {
    /// Opens the microphone, also while always-on listening is off, and replaces the voiceprint of the current one
    /// at the end. Cancel by ending the iteration. Throws a `Problem`.
    /// - Parameter language: Its sentences come first. Those of the other language always follow.
    func enroll(in language: Locale.Language) -> AsyncThrowingStream<EnrollmentEvent, any Error>
    /// For someone who does not speak this language: leaves out the rest of its sentences. Does nothing unless they are
    /// being read. Only one language can be skipped, so at least three sentences are read.
    func skipSentences(in language: Locale.Language) async
    func enrolledMicrophones() async throws -> [Microphone]
    /// Those whose voiceprint was made with older sentences. It still works, but a new one is better.
    func outdatedMicrophones() async throws -> [Microphone]
    /// Deletes one voiceprint, or all of them.
    func forgetVoice(for microphone: Microphone?) async throws
}

/// The sentences to read aloud: three in German and three in English, because a voice sounds a little different in each
/// language. Together about 25 seconds.
public enum EnrollmentSentences {
    /// Goes up when new sentences make a better voiceprint than the ones before. 1 was five in the interface language.
    public static let version = 2
    /// In each language.
    public static let count = 3

    /// The language of the interface first, then the other one.
    public static func languages(first: Locale.Language) -> [Locale.Language] {
        (first.languageCode?.identifier == "de" ? ["de", "en"] : ["en", "de"]).map(Locale.Language.init(identifier:))
    }

    /// The words of a sentence as they are counted in `EnrollmentEvent.hearing`, each with its punctuation.
    public static func words(in sentence: String) -> [String] {
        sentence.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public static func all(in language: Locale.Language) -> [String] {
        let code = language.languageCode?.identifier == "de" ? "de" : "en"
        let bundle = Bundle.module.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .module
        return (1...count).map { bundle.localizedString(forKey: "enrollment.sentence.\($0)", value: nil, table: nil) }
    }
}
