import Foundation
import OSLog

/// Tells in the system log where the time of an agent goes. Fixed words and numbers only, never any content.
enum AgentTiming {
    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "agent")

    static func started(after duration: Duration) {
        logger.notice("start \(duration / .milliseconds(1), format: .fixed(precision: 0), privacy: .public) ms")
    }

    /// From the message until the first word or tool of the answer.
    static func replied(after duration: Duration) {
        logger.notice("first reply \(duration / .milliseconds(1), format: .fixed(precision: 0), privacy: .public) ms")
    }

    /// The provider did not answer, and the agent tries again.
    static func retried(attempt: Int, status: Int?) {
        logger.notice("retry \(attempt, privacy: .public) status \(status ?? 0, privacy: .public)")
    }
}
