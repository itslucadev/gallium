import AVFAudio
import Core
import Synchronization
import Voice

/// Plays one answer at a time. Whatever still arrives for an older one is ignored, so stopping is a matter of
/// microseconds, whoever is still busy.
final class SpeechPlayer: Sendable {
    enum Event: Sendable, Equatable {
        case started
        case reached(Int)
        /// The output does not work. Nothing more follows.
        case failed(Problem)
    }

    private struct State {
        var queue = PlaybackQueue()
        var turn = 0
        var events: AsyncStream<Event>.Continuation?
        var hasStarted = false
        /// Counts for the next answers too.
        var isHeld = false
        /// The last second that was played of this answer.
        var last: [Float] = []
        var listeners: [Int: AsyncStream<PlayedAudio>.Continuation] = [:]
        var nextListener = 0
        /// Keeps the output running while there is something to do.
        var loop: Task<Void, Never>?
        var isLooping = false
    }

    private static let tick = Duration.milliseconds(10)
    /// The output stays open for a moment, for the next answer.
    private static let idleTicks = 200
    private static let stalledTicks = 500

    private let output: any AudioOutput
    private let state = Mutex(State())
    /// Keeps events in order when two threads hand over records. Taken before `state`.
    private let delivery = Mutex(())

    init(output: any AudioOutput) { self.output = output }

    deinit { state.withLock { $0.loop?.cancel() } }

    // MARK: An answer

    /// Starts a new answer and silences the one before. The events end when everything was played.
    func begin() -> (turn: Int, events: AsyncStream<Event>) {
        silence()
        let (events, continuation) = AsyncStream<Event>.makeStream()
        let turn = state.withLock { state in
            state.events = continuation
            state.hasStarted = false
            startLoop(&state)
            return state.turn
        }
        return (turn, events)
    }

    /// Silent at once, and the events end. With a turn only if that one is still speaking.
    func silence(_ turn: Int? = nil) {
        deliver()
        let old = state.withLock { state -> (PlaybackQueue, AsyncStream<Event>.Continuation?)? in
            guard turn == nil || turn == state.turn else { return nil }
            state.turn += 1
            var queue = PlaybackQueue(after: state.queue)
            if state.isHeld { queue.pause() }
            state.last = []
            swap(&queue, &state.queue)
            defer { state.events = nil }
            return (queue, state.events)
        }
        old?.1?.finish()
    }

    /// Silent within a few milliseconds, or goes on from the last pause between words.
    func hold(_ isHeld: Bool) {
        deliver()
        state.withLock { state in
            guard state.isHeld != isHeld else { return }
            state.isHeld = isHeld
            if isHeld {
                state.queue.pause()
            } else {
                state.queue.resume(after: Self.lastWords(of: state.last))
                state.last = []
            }
        }
    }

    /// From the quietest moment on, so that no word begins in the middle.
    static func lastWords(of played: [Float]) -> ArraySlice<Float> {
        let window = Int(PlaybackQueue.sampleRate * 0.02)
        let starts = stride(from: 0, to: played.count - window, by: window)
        func loudness(_ start: Int) -> Float { played[start..<start + window].reduce(0) { $0 + $1 * $1 } }
        guard let quietest = starts.min(by: { loudness($0) < loudness($1) }) else { return [] }
        return played[quietest...]
    }

    func play(_ samples: [Float], turn: Int) { change(turn) { $0.add(samples) } }

    /// Reported as `reached` when the sound before it was played.
    func mark(_ id: Int, turn: Int) { change(turn) { $0.addMark(id) } }

    /// Takes back what was not played yet, down to this position.
    func cut(to position: Int, turn: Int) { change(turn) { $0.cut(to: position) } }

    /// No more sound for this answer.
    func end(turn: Int) { change(turn) { $0.isEnded = true } }

    /// Samples added to the current answer so far.
    func position(turn: Int) -> Int { state.withLock { $0.turn == turn ? $0.queue.added : 0 } }

    private func change(_ turn: Int, _ change: (inout PlaybackQueue) -> Void) {
        state.withLock { state in
            if state.turn == turn { change(&state.queue) }
        }
    }

    // MARK: Reference

    func playedAudio() -> AsyncStream<PlayedAudio> {
        let (stream, continuation) = AsyncStream<PlayedAudio>.makeStream(bufferingPolicy: .bufferingNewest(1_000))
        let id = state.withLock { state in
            state.nextListener += 1
            state.listeners[state.nextListener] = continuation
            return state.nextListener
        }
        continuation.onTermination = { [weak self] _ in
            // Dropped outside the lock: freeing a stream ends it, which leads back here.
            _ = self?.state.withLock { $0.listeners.removeValue(forKey: id) }
        }
        return stream
    }

    // MARK: Output

    private func startLoop(_ state: inout State) {
        guard !state.isLooping else { return }
        state.isLooping = true
        // The last loop may still be closing the output.
        let last = state.loop
        state.loop = Task { [weak self, output] in
            await last?.value
            self?.watch.withLock { $0 = Watch() }
            let ticks = AVAudioTime.hostTime(forSeconds: 1)
            let ticksPerSample = Double(ticks) / PlaybackQueue.sampleRate
            do {
                try await output.start { [weak self] buffer, hostTime in
                    guard let self else { return buffer.update(repeating: 0) }
                    self.state.withLock {
                        $0.queue.play(into: buffer, hostTime: hostTime, ticksPerSample: ticksPerSample)
                    }
                }
                while let self, self.keepsRunning() { try? await Task.sleep(for: Self.tick) }
            } catch {
                self?.fail(.unexpected(detail: "audio output did not start: \((error as NSError).code)"))
            }
            await output.stop()
        }
    }

    /// Counts how long nothing happened. Only the loop uses it.
    private struct Watch {
        var idle = 0
        var stalled = 0
        var played = 0
    }
    private let watch = Mutex(Watch())

    /// One tick of the loop: hands over what was played and finds out whether to go on.
    private func keepsRunning() -> Bool {
        deliver()
        let (isActive, isWaiting, played) = state.withLock { state in
            if state.queue.isFinished, let events = state.events {
                state.events = nil
                events.finish()
            }
            return (state.events != nil, state.queue.isWaitingForOutput, state.queue.played)
        }
        let watch = watch.withLock { watch in
            watch.idle = isActive ? 0 : watch.idle + 1
            watch.stalled = isWaiting && played == watch.played ? watch.stalled + 1 : 0
            watch.played = played
            return watch
        }
        if watch.stalled > Self.stalledTicks {
            fail(.unexpected(detail: "audio output stalled"))
            return false
        }
        guard watch.idle > Self.idleTicks || Task.isCancelled else { return true }
        // Unless a new answer began in between.
        return state.withLock { state in
            state.isLooping = state.events != nil && !Task.isCancelled
            return state.isLooping
        }
    }

    private func fail(_ problem: Problem) {
        let events = state.withLock { state in
            state.isLooping = false
            defer { state.events = nil }
            return state.events
        }
        events?.yield(.failed(problem))
        events?.finish()
    }

    private func deliver() {
        delivery.withLock { _ in
            let (taken, events, listeners, starts) = state.withLock { state in
                let taken = state.queue.takeRecords()
                let hasSound = taken.records.contains {
                    if case .played(_, _, _, isFadeOut: false) = $0 { true } else { false }
                }
                let starts = hasSound && !state.hasStarted
                if hasSound { state.hasStarted = true }
                for case .played(let samples, let range, _, isFadeOut: false) in taken.records {
                    state.last += samples[range]
                }
                state.last = Array(state.last.suffix(Int(PlaybackQueue.sampleRate)))
                return (taken, state.events, Array(state.listeners.values), starts)
            }
            if starts { events?.yield(.started) }
            for record in taken.records {
                switch record {
                case .reached(let id): events?.yield(.reached(id))
                case .played(let samples, let range, let hostTime, _):
                    guard !listeners.isEmpty else { continue }
                    let audio = PlayedAudio(
                        samples: Array(samples[range]), sampleRate: PlaybackQueue.sampleRate, hostTime: hostTime)
                    for listener in listeners { listener.yield(audio) }
                }
            }
        }
    }
}
