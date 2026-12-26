import Core
import Foundation
import Synchronization

/// Carries the pilot's questions to the session. Create it first, give it to the pilot and then to the session.
public final class SessionContact: UserContact {
    private struct Link { weak var session: LiveSession? }

    private let link = Mutex(Link())

    public init() {}

    func connect(_ session: LiveSession) {
        link.withLock { $0.session = session }
    }

    /// Shows the user a problem that does not end the request, for example that another voice took over.
    public func report(_ problem: Problem) {
        guard let session = link.withLock({ $0.session }) else { return }
        Task { await session.report(problem) }
    }

    /// Without a session nobody can agree.
    public func confirm(_ confirmation: Confirmation) async -> Bool {
        await link.withLock { $0.session }?.confirm(confirmation) ?? false
    }

    public func ask(_ question: String) async -> UserAnswer? {
        await link.withLock { $0.session }?.ask(question)
    }
}

/// Which request the current code works for. Inherited by the tasks the pilot starts, so that a question from a
/// cancelled request is never shown for the next one.
enum RunScope {
    @TaskLocal static var run: UUID?
}
