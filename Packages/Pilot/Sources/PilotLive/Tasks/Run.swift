import Core
import Foundation
import Pilot
import Synchronization

/// One running task or direct action: can be paused by the user's mouse and stopped for good.
final class Run: Sendable {
    private struct State {
        var isStopped = false
        var isPaused = false
        /// Before the first action there is nothing to take over: the mouse belongs to the user.
        var hasActed = false
        /// Above zero while Gallium waits for the user, who then needs the mouse.
        var userTurns = 0
        var ignoresMouseUntil: ContinuousClock.Instant
        var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
        var stopHandlers: [UUID: @Sendable () -> Void] = [:]
        var refused: Set<String> = []
        var trust: Trust
        var trail: AddressTrail
    }

    let caution: Caution
    /// One direct action instead of a task.
    let isSingleCall: Bool
    /// What the user said last, in their own words.
    let order: String
    private let state: Mutex<State>
    private let onPause: @Sendable (Bool) -> Void
    /// The mouse still moves right after the user pressed a button for Gallium.
    private let grace: Duration

    init(
        caution: Caution = .standard, trust: Trust, request: String = "", order: String = "",
        isSingleCall: Bool = false, grace: Duration = .seconds(1),
        onPause: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        self.isSingleCall = isSingleCall
        self.order = order
        self.caution = caution
        self.grace = grace
        self.onPause = onPause
        state = Mutex(State(ignoresMouseUntil: .now + grace, trust: trust, trail: AddressTrail(request: request)))
    }

    var isStopped: Bool { state.withLock { $0.isStopped } }

    /// Whether the user stands behind everything this run acts on. Never rises again.
    var trust: Trust { state.withLock { $0.trust } }
    func lowerTrust(to other: Trust) { state.withLock { $0.trust = $0.trust.and(other) } }

    /// Waits while paused; throws once stopped. Called before every single event.
    func checkpoint() async throws(CancellationError) {
        while true {
            if Task.isCancelled { throw CancellationError() }
            let isPaused = try state.withLock { state throws(CancellationError) in
                if state.isStopped { throw CancellationError() }
                return state.isPaused
            }
            if !isPaused { return }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let waits = state.withLock { state in
                        guard state.isPaused, !state.isStopped, !Task.isCancelled else { return false }
                        state.waiting[id] = continuation
                        return true
                    }
                    if !waits { continuation.resume() }
                }
            } onCancel: {
                state.withLock { $0.waiting.removeValue(forKey: id) }?.resume()
            }
        }
    }

    func stop() {
        let (waiting, handlers) = state.withLock { state in
            defer {
                state.isStopped = true
                state.waiting = [:]
                state.stopHandlers = [:]
            }
            return (state.waiting.values, state.stopHandlers.values)
        }
        for continuation in waiting { continuation.resume() }
        for handler in handlers { handler() }
    }

    /// Calls the handler once when the run stops, at once if it has stopped already.
    func onStop(_ handler: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        let isStopped = state.withLock { state in
            if !state.isStopped { state.stopHandlers[id] = handler }
            return state.isStopped
        }
        if isStopped { handler() }
        return id
    }

    func removeStopHandler(_ id: UUID) { state.withLock { _ = $0.stopHandlers.removeValue(forKey: id) } }

    /// Gallium is about to use the Mac. From now on the user's mouse means taking over.
    func beginActing() {
        state.withLock { state in
            guard !state.hasActed else { return }
            state.hasActed = true
            state.ignoresMouseUntil = .now + grace
        }
    }

    /// The user moved the mouse.
    func takeOver() {
        let pauses = state.withLock { state in
            guard state.hasActed, !state.isStopped, !state.isPaused, state.userTurns == 0,
                .now >= state.ignoresMouseUntil
            else { return false }
            state.isPaused = true
            return true
        }
        if pauses { onPause(true) }
    }

    func resume() {
        let waiting: [CheckedContinuation<Void, Never>]? = state.withLock { state in
            guard state.isPaused, !state.isStopped else { return nil }
            state.isPaused = false
            state.ignoresMouseUntil = .now + grace
            defer { state.waiting = [:] }
            return Array(state.waiting.values)
        }
        guard let waiting else { return }
        onPause(false)
        for continuation in waiting { continuation.resume() }
    }

    /// Waits for the user, or for anything else that must end when the run stops or the time is up; then nil.
    func wait<T: Sendable>(
        atMost limit: Duration, forUser: Bool = false, _ operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        if forUser { state.withLock { $0.userTurns += 1 } }
        defer {
            if forUser {
                state.withLock { state in
                    state.userTurns -= 1
                    state.ignoresMouseUntil = .now + grace
                }
            }
        }
        // Not a task group: that would wait for an operation that ignores being cancelled.
        let (stream, continuation) = AsyncStream<T?>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let id = onStop { continuation.yield(nil) }
        let work = Task { continuation.yield(await operation()) }
        let timer = Task {
            try? await Task.sleep(for: limit)
            if !Task.isCancelled { continuation.yield(nil) }
        }
        defer {
            work.cancel()
            timer.cancel()
            removeStopHandler(id)
        }
        for await result in stream { return self.isStopped ? nil : result }
        return nil
    }

    /// Remembers a no for the whole run, so that nobody is asked until they give in. The keys name what was refused and
    /// not why Gallium asked: another reason or a judge that has changed its mind does not undo a no.
    func remember(refusal keys: [String]) { state.withLock { $0.refused.formUnion(keys) } }
    func wasRefused(_ keys: [String]) -> Bool { state.withLock { !$0.refused.isDisjoint(with: keys) } }

    var trail: AddressTrail { state.withLock { $0.trail } }
    func visit(_ screen: ScreenState) { state.withLock { $0.trail.visit(screen.pages, links: screen.links) } }
    func opened(_ url: URL, isAgreed: Bool) { state.withLock { $0.trail.add(url, isAgreed: isAgreed) } }
}
