import Foundation
import Synchronization

/// Voice for tests: silent, and "speaks" every piece of text as it arrives, also while it is held.
public final class FakeSpeechOutput: SpeechOutput {
    private let running = Mutex<Task<Void, Never>?>(nil)

    public init() {}

    public func hold(_ isHeld: Bool) {}

    public func speak(
        _ text: AsyncStream<String>, language: Locale.Language?
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        let (events, continuation) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
        let task = Task {
            var hasStarted = false
            for await piece in text where !Task.isCancelled {
                if !hasStarted { continuation.yield(.started) }
                hasStarted = true
                continuation.yield(.spoke(piece))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        running.withLock { current in
            current?.cancel()
            current = task
        }
        return events
    }

    public func stop() async {
        let task = running.withLock { current in
            defer { current = nil }
            return current
        }
        task?.cancel()
        await task?.value
    }
}
