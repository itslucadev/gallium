import Hearing
import OSLog

/// Why speech was not passed on, for the system log. Fixed words and lengths only, never what was said.
enum HearingLog {
    enum Loss: String {
        /// The Mac was playing without a recording, and the voice is not known to be the user's.
        case unproven
        /// It may have been the Mac, and the voice is someone else's.
        case otherVoice
        /// No words in it.
        case noWords
    }

    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "hearing")

    static func echo(_ echo: EchoHandling, knowsMac: Bool) {
        logger.notice(
            "echo \(String(describing: echo), privacy: .public), system audio heard \(knowsMac, privacy: .public)")
    }

    static func began(overOwnVoice: Bool, isProven: Bool, echo: EchoHandling) {
        guard overOwnVoice else { return }
        logger.notice(
            """
            speech over own voice, \(isProven ? "at once" : "held back", privacy: .public), \
            echo \(String(describing: echo), privacy: .public)
            """)
    }

    /// Its words count only at the end of speech.
    static func withheld(voice: VoiceMatch, overOwnVoice: Bool) {
        logger.notice(
            """
            words held back until the end, the Mac may be audible: voice \(voice.rawValue, privacy: .public), \
            own voice \(overOwnVoice, privacy: .public)
            """)
    }

    static func lost(_ loss: Loss, voice: VoiceMatch, seconds: Double, overOwnVoice: Bool) {
        logger.notice(
            """
            speech dropped: \(loss.rawValue, privacy: .public), voice \(voice.rawValue, privacy: .public), \
            \(seconds, format: .fixed(precision: 1), privacy: .public) s, own voice \(overOwnVoice, privacy: .public)
            """)
    }

    /// Then a short command is understood worse, see `ShortSpeech`.
    static func clipsLeftOut(after: Duration, each: Duration) {
        let (after, each) = (Int(after / .milliseconds(1)), Int(each / .milliseconds(1)))
        logger.notice(
            "busy Mac, short speech not compared: \(after, privacy: .public) ms used, \(each, privacy: .public) ms each"
        )
    }

    static func speechModelFailed(_ name: String) {
        logger.error("speech model \(name, privacy: .public) failed, going on with the standard")
    }
}
