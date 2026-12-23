/// A piece of Gallium's own sound, on its way to the speaker.
public struct PlayedAudio: Sendable, Equatable {
    /// One channel, -1 to 1.
    public let samples: [Float]
    public let sampleRate: Double
    /// When the first sample leaves the speaker, in the clock of `mach_absolute_time`, like the time of recorded audio.
    public let hostTime: UInt64

    public init(samples: [Float], sampleRate: Double, hostTime: UInt64) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.hostTime = hostTime
    }
}

/// The reference for echo cancellation.
public protocol PlayedAudioSource: Sendable {
    /// Exactly what is played, from now on and across all answers. Between two pieces there is silence.
    /// A slow reader loses the oldest pieces.
    func playedAudio() -> AsyncStream<PlayedAudio>
}
