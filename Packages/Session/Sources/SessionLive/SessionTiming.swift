import OSLog

/// When a request reached a step, counted from its acceptance. Has no room for content on purpose.
public struct SessionTiming: Sendable, Equatable {
    public enum Step: String, Sendable {
        case decided, firstText, firstAction, finished, failed, cancelled
        /// How long a harmless step took that was done while the user was still speaking.
        case firstStep
        /// The request began in a pause, but the user went on.
        case withdrawn
    }

    public let step: Step
    public let elapsed: Duration

    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "session")

    /// Writes to the system log.
    @Sendable public static func log(_ timing: SessionTiming) {
        logger.info(
            """
            \(timing.step.rawValue, privacy: .public) after \
            \(timing.elapsed / .milliseconds(1), format: .fixed(precision: 1), privacy: .public) ms
            """)
    }
}
