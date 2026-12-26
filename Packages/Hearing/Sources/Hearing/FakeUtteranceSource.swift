import Foundation
import Synchronization

/// Hearing for tests: delivers what the test sends and records what it is told.
public final class FakeUtteranceSource: ListeningControl {
    public enum Command: Sendable, Equatable {
        case setMode(ListeningMode)
        case setMicrophone(isOff: Bool)
        case talk(Bool)
        case ownVoice(Bool)
        case listenDuringCall
    }

    private let continuation = Mutex<AsyncThrowingStream<HearingEvent, any Error>.Continuation?>(nil)
    private let recorded = Mutex<[Command]>([])
    private let snapshotStream = AsyncStream<ListeningSnapshot>.makeStream()
    private let levelStream = AsyncStream<Float>.makeStream()

    public init() {
        snapshotStream.continuation.yield(ListeningSnapshot())
    }

    public var isListening: Bool { continuation.withLock { $0 != nil } }
    public var commands: [Command] { recorded.withLock { $0 } }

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

    public func send(_ snapshot: ListeningSnapshot) { snapshotStream.continuation.yield(snapshot) }
    public func send(level: Float) { levelStream.continuation.yield(level) }

    /// One reader only.
    public func snapshots() -> AsyncStream<ListeningSnapshot> { snapshotStream.stream }
    /// One reader only.
    public func levels() -> AsyncStream<Float> { levelStream.stream }

    public func setMode(_ mode: ListeningMode) async { record(.setMode(mode)) }
    public func setMicrophone(isOff: Bool) async { record(.setMicrophone(isOff: isOff)) }
    public func talk(_ isDown: Bool) async { record(.talk(isDown)) }
    public func ownVoice(isAudible: Bool) async { record(.ownVoice(isAudible)) }
    public func listenDuringCall() async { record(.listenDuringCall) }

    private func record(_ command: Command) { recorded.withLock { $0.append(command) } }
}
