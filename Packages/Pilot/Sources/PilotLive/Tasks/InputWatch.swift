import Foundation
import Synchronization

/// Tells from raw input when the user takes over and when the emergency brake is pulled.
struct TakeoverDetector: Sendable {
    enum Signal: Sendable, Equatable { case takeOver, stop }

    /// Events with this mark are Gallium's own.
    let ownMark: Int64
    /// A bump against the table is not a takeover.
    private static let distance = 12.0
    private static let pause = 0.3
    private static let doublePress = 0.6

    private var moved = 0.0
    private var lastMove = -Double.infinity
    private var lastEscape = -Double.infinity

    init(ownMark: Int64) {
        self.ownMark = ownMark
    }

    mutating func handle(_ input: RawInput) -> Signal? {
        guard input.mark != ownMark else { return nil }
        switch input.kind {
        case .move(let distance):
            if input.time - lastMove > Self.pause { moved = 0 }
            lastMove = input.time
            moved += distance
            guard moved >= Self.distance else { return nil }
            moved = 0
            return .takeOver
        case .click, .scroll:
            return .takeOver
        case .escape(isRepeat: true):
            return nil
        case .escape(isRepeat: false):
            guard input.time - lastEscape <= Self.doublePress else {
                lastEscape = input.time
                return nil
            }
            lastEscape = -.infinity
            return .stop
        }
    }
}

/// Watches the user's mouse and Esc key while something runs or somebody listens for the emergency brake.
final class InputWatch: Sendable {
    private struct State {
        var detector: TakeoverDetector
        var runs: [ObjectIdentifier: Run] = [:]
        var brakes: [UUID: AsyncStream<Void>.Continuation] = [:]
        var isWatching = false
        /// Since when every click was seen.
        var watchesSince: ContinuousClock.Instant?
        var lastClick: ContinuousClock.Instant?
    }

    private let source: any UserInputSource
    private let state: Mutex<State>

    init(source: any UserInputSource, ownMark: Int64) {
        self.source = source
        state = Mutex(State(detector: TakeoverDetector(ownMark: ownMark)))
    }

    /// False if the user could not stop the run. Then nothing may run.
    func add(_ run: Run) -> Bool {
        state.withLock { state in
            guard startWatching(&state) else { return false }
            state.runs[ObjectIdentifier(run)] = run
            return true
        }
    }

    func remove(_ run: Run) {
        state.withLock { state in
            state.runs[ObjectIdentifier(run)] = nil
            stopWatchingIfUnused(&state)
        }
    }

    /// An element for every time the user pressed Esc twice.
    func emergencyStops() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { state in
                state.brakes[id] = nil
                self?.stopWatchingIfUnused(&state)
            }
        }
        state.withLock { state in
            state.brakes[id] = continuation
            _ = startWatching(&state)
        }
        return stream
    }

    /// Whether the user may have clicked since then. Cursor and selection may be elsewhere now.
    func mayHaveClicked(since time: ContinuousClock.Instant) -> Bool {
        state.withLock { state in
            guard state.isWatching, let start = state.watchesSince, start <= time else { return true }
            return state.lastClick.map { $0 >= time } ?? false
        }
    }

    func resume() { for run in state.withLock({ Array($0.runs.values) }) { run.resume() } }

    private func startWatching(_ state: inout State) -> Bool {
        if !state.isWatching {
            state.isWatching = source.start { [weak self] in self?.receive($0) }
            state.watchesSince = .now
        }
        return state.isWatching
    }

    private func stopWatchingIfUnused(_ state: inout State) {
        guard state.isWatching, state.runs.isEmpty, state.brakes.isEmpty else { return }
        source.stop()
        state.isWatching = false
    }

    private func receive(_ input: RawInput) {
        let (signal, runs, brakes) = state.withLock { state in
            if input.kind == .click { state.lastClick = .now }
            return (state.detector.handle(input), Array(state.runs.values), Array(state.brakes.values))
        }
        switch signal {
        case .takeOver:
            for run in runs {
                if input.kind == .click { run.userClicked() }
                run.takeOver()
            }
        case .stop:
            for run in runs { run.stop() }
            for brake in brakes { brake.yield() }
        case nil: break
        }
    }
}
