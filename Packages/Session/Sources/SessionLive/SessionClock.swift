import Foundation

/// Time for the session; tests move it by hand.
struct SessionClock: Sendable {
    /// The same clock that hearing measures speech with.
    var now: @Sendable () -> ContinuousClock.Instant
    /// Throws when cancelled.
    var sleep: @Sendable (Duration) async throws -> Void
    /// For deadlines that the UI counts down to.
    var date: @Sendable () -> Date

    static func live() -> SessionClock {
        SessionClock(now: { .now }, sleep: { try await Task.sleep(for: $0) }, date: { Date() })
    }

    /// Nil if there is no result in time. Never waits longer, even if the operation ignores that it was cancelled.
    func limit<Result: Sendable>(
        _ limit: Duration, _ operation: @escaping @Sendable () async -> Result?
    ) async -> Result? {
        let (results, continuation) = AsyncStream<Result?>.makeStream()
        let work = Task { _ = continuation.yield(await operation()) }
        let timer = Task {
            try? await sleep(limit)
            continuation.yield(nil)
        }
        defer {
            work.cancel()
            timer.cancel()
        }
        for await result in results { return result }
        return nil
    }
}
