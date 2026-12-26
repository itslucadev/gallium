/// The sound waiting to be played, and a record of what was played. The audio thread takes from it, so taking neither
/// frees memory nor looks further than it has to.
struct PlaybackQueue {
    enum Item {
        case samples([Float])
        /// The end of a sentence.
        case mark(Int)
    }

    enum Record {
        case played(samples: [Float], range: Range<Int>, hostTime: UInt64, isFadeOut: Bool)
        case reached(Int)
    }

    static let sampleRate = 24_000.0
    /// Sound arrives in bursts. This much has to be there before it starts, 100 ms, or the end of a sentence.
    private static let lead = 2_400
    /// Stopping within 5 ms avoids a click.
    private static let fadeLength = 120

    private var fadeOut: [Float]
    private var items: [Item] = []
    private var head = 0
    /// Played samples of the item at `head`.
    private var offset = 0
    private var marksAhead = 0
    private var isHolding = true
    private var records: [Record] = []

    /// Samples added and played since the start.
    private(set) var added = 0
    private(set) var played = 0
    /// Silent for a while. What comes in meanwhile waits.
    private(set) var isPaused = false
    /// Nothing more is coming.
    var isEnded = false

    /// Silent, except for the fade-out of what was playing before.
    init(after previous: PlaybackQueue? = nil) {
        fadeOut = previous?.fadedRest ?? []
        records.reserveCapacity(256)
    }

    /// Whether everything was played and reported, and nothing more is coming.
    var isFinished: Bool { isEnded && head == items.count && records.isEmpty }

    /// Whether there is something the audio thread should have taken by now.
    var isWaitingForOutput: Bool { !isPaused && head < items.count && (!isHolding || canStart) }

    private var canStart: Bool { added - played >= Self.lead || marksAhead > 0 || isEnded }

    private var fadedRest: [Float] {
        guard !isPaused, !isHolding, head < items.count, case .samples(let samples) = items[head] else { return [] }
        let rest = samples[offset...].prefix(Self.fadeLength)
        return rest.enumerated().map { $1 * (1 - Float($0 + 1) / Float(rest.count)) }
    }

    // MARK: Adding

    mutating func add(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        items.append(.samples(samples))
        added += samples.count
    }

    mutating func addMark(_ id: Int) {
        items.append(.mark(id))
        marksAhead += 1
    }

    /// Takes back sound that was not played yet, down to this many added samples. Never goes back past a mark.
    mutating func cut(to target: Int) {
        while added > max(target, played), items.count > head, case .samples(let samples) = items[items.count - 1] {
            let start = items.count - 1 == head ? offset : 0
            let excess = min(added - max(target, played), samples.count - start)
            if excess == samples.count - start, start == 0 {
                items.removeLast()
            } else {
                items[items.count - 1] = .samples(Array(samples.dropLast(excess)))
            }
            added -= excess
        }
    }

    // MARK: Pausing

    mutating func pause() {
        guard !isPaused else { return }
        fadeOut = fadedRest
        isPaused = true
    }

    /// - Parameter again: The last samples that were played, to be played once more.
    mutating func resume(after again: ArraySlice<Float> = []) {
        guard isPaused else { return }
        isPaused = false
        fadeOut = []
        isHolding = true
        guard !again.isEmpty else { return }
        if head < items.count, case .samples(let samples) = items[head] {
            items[head] = .samples(Array(again) + samples[offset...])
        } else {
            items.insert(.samples(Array(again)), at: head)
        }
        offset = 0
        played -= again.count
    }

    // MARK: Playing

    /// Fills the buffer, with silence where nothing is there. Runs on the audio thread.
    mutating func play(into output: UnsafeMutableBufferPointer<Float>, hostTime: UInt64, ticksPerSample: Double) {
        output.update(repeating: 0)
        var filled = 0
        func time() -> UInt64 { hostTime + UInt64(Double(filled) * ticksPerSample) }
        if !fadeOut.isEmpty {
            filled = min(fadeOut.count, output.count)
            for index in 0..<filled { output[index] = fadeOut[index] }
            records.append(.played(samples: fadeOut, range: 0..<filled, hostTime: hostTime, isFadeOut: true))
            fadeOut = []
        }
        guard !isPaused else { return }
        if isHolding {
            guard canStart else { return }
            isHolding = false
        }
        while head < items.count {
            switch items[head] {
            case .mark(let id):
                records.append(.reached(id))
                marksAhead -= 1
                head += 1
            case .samples(let samples):
                guard filled < output.count else { return }
                let range = offset..<min(samples.count, offset + output.count - filled)
                samples.withUnsafeBufferPointer { source in
                    for index in range { output[filled + index - range.lowerBound] = source[index] }
                }
                records.append(.played(samples: samples, range: range, hostTime: time(), isFadeOut: false))
                filled += range.count
                played += range.count
                offset = range.upperBound
                if offset == samples.count {
                    head += 1
                    offset = 0
                }
            }
        }
        // Ran dry: gather a new lead instead of stuttering.
        if filled < output.count { isHolding = true }
    }

    /// Hands over the record and drops what was played. The caller frees both, outside of any lock.
    mutating func takeRecords() -> (records: [Record], garbage: [Item]) {
        guard !records.isEmpty else { return ([], []) }
        var taken: [Record] = []
        taken.reserveCapacity(256)
        swap(&taken, &records)
        let garbage = Array(items[..<head])
        items.removeSubrange(..<head)
        head = 0
        return (taken, garbage)
    }
}
