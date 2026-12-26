import Foundation
import OSLog

/// Tells in the system log where the time of a step goes. Fixed words and numbers only, never any content.
enum PilotTiming: String {
    /// Reading the front window, with how many elements were found.
    case observe
    /// Taking and encoding the picture.
    case picture
    /// Asking the decision model about risk.
    case judge
    /// Waiting for the user, for the end of a sentence or for their mouse.
    case wait
    /// Doing it, with the flight of the pointer.
    case perform
    /// Until the screen came to rest.
    case settle
    /// A whole call.
    case call
    /// From the result of one call to the next one.
    case model

    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "pilot")

    func took(since start: ContinuousClock.Instant, count: Int = 0) {
        let time = (ContinuousClock.now - start) / .milliseconds(1)
        Self.logger.notice(
            "\(rawValue, privacy: .public) \(time, format: .fixed(precision: 0), privacy: .public) ms \(count, privacy: .public)"
        )
    }
}
