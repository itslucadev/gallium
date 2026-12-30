import OSLog

/// How long one step took and how it ended. Has no room for content on purpose: no text, names or labels.
public struct StepTiming: Sendable, Equatable {
    public enum Step: String, Sendable {
        /// Opening the connection.
        case connect
        /// Finding apps and controls and writing the request.
        case build
        /// From sending until an answer or the decision to go on without one.
        case ask
        /// The fixed phrases, after the model did not answer.
        case phrases
        /// The local model, without the check by the decision model.
        case local
    }

    public enum Purpose: String, Sendable { case prepare, decide, confirm, locate, check, risk }

    public enum Outcome: String, Sendable {
        case answered, tooSlow, offline, failed, malformed, rejectedKey, usedUp, cancelled
    }

    public let step: Step
    public let purpose: Purpose
    public let duration: Duration
    public let outcome: Outcome
    /// Requests sent; 2 if the first one was slow.
    public let attempts: Int
}

extension StepTiming {
    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "decider")

    /// Writes to the system log.
    @Sendable public static func log(_ timing: StepTiming) {
        logger.info(
            """
            \(timing.purpose.rawValue, privacy: .public) \(timing.step.rawValue, privacy: .public) \
            \(timing.duration / .milliseconds(1), format: .fixed(precision: 1), privacy: .public) ms \
            \(timing.outcome.rawValue, privacy: .public) attempts \(timing.attempts, privacy: .public)
            """)
    }
}
