import Hearing
import Synchronization

/// Hearing that gets ready only when the user wants it. Getting ready makes macOS ask for the microphone and downloads
/// the speech models. On the first launch both wait until onboarding has explained them, or the talk key is pressed.
public final class PatientHearing: ListeningControl {
    private struct State {
        var isWanted = false
        var mode: ListeningMode?
        /// The start that is waiting. `stop` ends it, or the microphone would open after it was switched off.
        var waiting: Task<Void, Never>?
    }

    private let hearing: any ListeningControl
    private let isUndecided: @Sendable () -> Bool
    private let interval: Duration
    private let state = Mutex(State())

    /// `isUndecided` tells whether macOS has never asked for the microphone.
    public init(
        hearing: any ListeningControl, checkingEvery interval: Duration = .seconds(1),
        isUndecided: @escaping @Sendable () -> Bool
    ) {
        self.hearing = hearing
        self.interval = interval
        self.isUndecided = isUndecided
    }

    public func start() -> AsyncThrowingStream<HearingEvent, any Error> {
        guard mustWait else { return hearing.start() }
        let (stream, continuation) = AsyncThrowingStream<HearingEvent, any Error>.makeStream()
        let task = Task {
            while mustWait, !Task.isCancelled { try? await Task.sleep(for: interval) }
            // Under the lock, so that a `stop` comes either before or after it.
            let events = state.withLock { _ in Task.isCancelled ? nil : hearing.start() }
            guard let events else { return continuation.finish() }
            do {
                for try await event in events { continuation.yield(event) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        state.withLock { state in
            state.waiting?.cancel()
            state.waiting = task
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func stop() async {
        state.withLock { state in
            state.waiting?.cancel()
            state.waiting = nil
        }
        await hearing.stop()
    }

    public func setMode(_ mode: ListeningMode) async {
        // The mode at the start is no wish of the user, a change to always-on is.
        state.withLock { state in
            if mode == .always, state.mode == .whileKeyHeld { state.isWanted = true }
            state.mode = mode
        }
        await hearing.setMode(mode)
    }

    public func setMicrophone(isOff: Bool) async { await hearing.setMicrophone(isOff: isOff) }

    public func talk(_ isDown: Bool) async {
        if isDown { want() }
        await hearing.talk(isDown)
    }

    public func snapshots() -> AsyncStream<ListeningSnapshot> { hearing.snapshots() }
    public func levels() -> AsyncStream<Float> { hearing.levels() }
    public func ownVoice(isAudible: Bool) async { await hearing.ownVoice(isAudible: isAudible) }
    public func listenDuringCall() async { await hearing.listenDuringCall() }

    private var mustWait: Bool { !state.withLock { $0.isWanted } && isUndecided() }
    private func want() { state.withLock { $0.isWanted = true } }
}
