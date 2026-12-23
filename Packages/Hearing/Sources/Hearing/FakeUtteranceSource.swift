import Synchronization

/// Hearing for tests: delivers what the test sends.
public final class FakeUtteranceSource: UtteranceSource {
    private let continuation = Mutex<AsyncThrowingStream<HearingEvent, any Error>.Continuation?>(nil)

    public init() {}

    public var isListening: Bool { continuation.withLock { $0 != nil } }

    public func start() -> AsyncThrowingStream<HearingEvent, any Error> {
        let (stream, new) = AsyncThrowingStream<HearingEvent, any Error>.makeStream()
        continuation.withLock { current in
            current?.finish()
            current = new
        }
        return stream
    }

    public func stop() async {
        continuation.withLock { current in
            current?.finish()
            current = nil
        }
    }

    /// Dropped while not listening, like speech with the microphone off.
    public func send(_ event: HearingEvent) {
        continuation.withLock { _ = $0?.yield(event) }
    }
}
