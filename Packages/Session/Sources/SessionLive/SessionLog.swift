import Hearing
import OSLog

/// What the session did with speech, for the system log. Fixed words only, never what was said.
enum SessionLog {
    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "session")

    /// These words were taken for Gallium's own voice.
    static func echo(isFinal: Bool, voice: VoiceMatch) {
        logger.notice(
            """
            own words heard, \(isFinal ? "speech dropped" : "waiting", privacy: .public), \
            voice \(voice.rawValue, privacy: .public)
            """)
    }
}
