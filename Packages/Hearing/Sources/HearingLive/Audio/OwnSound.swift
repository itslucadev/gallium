import Foundation

/// A piece of Gallium's own voice, on its way to the speaker.
public struct OwnSound: Sendable {
    /// One channel, -1 to 1.
    let samples: [Float]
    let sampleRate: Double
    /// When the first sample leaves the speaker.
    let time: ContinuousClock.Instant

    public init(samples: [Float], sampleRate: Double, time: ContinuousClock.Instant) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.time = time
    }

    /// - Parameter hostTime: In the clock of `mach_absolute_time`.
    public init(samples: [Float], sampleRate: Double, hostTime: UInt64) {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let now = mach_absolute_time()
        let ticks = hostTime >= now ? Double(hostTime - now) : -Double(now - hostTime)
        let distance = Duration.nanoseconds(Int64(ticks * Double(base.numer) / Double(base.denom)))
        self.init(samples: samples, sampleRate: sampleRate, time: .now + distance)
    }
}

/// What Gallium itself played in the last moments, to take it out of the microphone where macOS does not record it:
/// before the recording of the Mac has begun, and without access to it.
struct OwnReference {
    /// Sound without a gap.
    private struct Stretch {
        let began: ContinuousClock.Instant
        let sampleRate: Double
        var samples: [Float]

        var ended: ContinuousClock.Instant { began + .seconds(Double(samples.count) / sampleRate) }
        func position(of time: ContinuousClock.Instant) -> Double {
            began.duration(to: time) / .seconds(1) * sampleRate
        }
    }

    /// Clocks are read a little early or late. Within this, a piece follows the one before without a gap.
    private static let jitter = Duration.milliseconds(5)
    private static let kept = Duration.seconds(3)

    private var stretches: [Stretch] = []
    /// Where the next read goes on, so that the jitter of the microphone does not move the sound to and fro.
    private var next: (position: Double, stretch: ContinuousClock.Instant)?
    /// Samples that are kept.
    var count: Int { stretches.reduce(0) { $0 + $1.samples.count } }
    private(set) var lastEnd: ContinuousClock.Instant?

    mutating func add(_ sound: OwnSound) {
        guard !sound.samples.isEmpty else { return }
        if let last = stretches.last, last.sampleRate == sound.sampleRate,
            abs(last.ended.duration(to: sound.time) / .seconds(1)) < Self.jitter / .seconds(1)
        {
            stretches[stretches.count - 1].samples += sound.samples
        } else {
            stretches.append(Stretch(began: sound.time, sampleRate: sound.sampleRate, samples: sound.samples))
        }
        lastEnd = stretches.last?.ended
        drop(before: sound.time - Self.kept)
    }

    /// Nothing is kept longer than needed, also while nobody reads.
    private mutating func drop(before time: ContinuousClock.Instant) {
        stretches.removeAll { $0.ended < time }
        guard let first = stretches.first, first.began < time - Self.kept else { return }
        let count = Int(first.position(of: time))
        let began = first.began + .seconds(Double(count) / first.sampleRate)
        if let next, next.stretch == first.began { self.next = (next.position - Double(count), began) }
        stretches[0] = Stretch(
            began: began, sampleRate: first.sampleRate, samples: Array(first.samples.dropFirst(count)))
    }

    /// Whether some of it was audible in the last `tail` before this moment, or will be.
    func isAudible(at time: ContinuousClock.Instant, tail: Duration) -> Bool {
        lastEnd.map { time < $0 + tail } ?? false
    }

    /// What was played from this moment on, silent where nothing was.
    mutating func read(_ count: Int, at time: ContinuousClock.Instant, sampleRate: Double) -> [Float] {
        drop(before: time - Self.kept)
        var output = [Float](repeating: 0, count: count)
        for stretch in stretches {
            var start = stretch.position(of: time)
            if let next, next.stretch == stretch.began,
                abs(next.position - start) < Self.jitter / .seconds(1) * stretch.sampleRate
            {
                start = next.position
            }
            let step = stretch.sampleRate / sampleRate
            guard start < Double(stretch.samples.count), start + Double(count) * step > 0 else { continue }
            for index in 0..<count {
                let position = start + Double(index) * step
                let before = Int(position.rounded(.down))
                guard before >= 0, before + 1 < stretch.samples.count else { continue }
                let share = Float(position - Double(before))
                output[index] = stretch.samples[before] * (1 - share) + stretch.samples[before + 1] * share
            }
            next = (start + Double(count) * step, stretch.began)
        }
        return output
    }
}
