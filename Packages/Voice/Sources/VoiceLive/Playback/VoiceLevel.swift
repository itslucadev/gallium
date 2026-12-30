import Accelerate
import Voice

/// Loudness of Gallium's own voice for the orb, on the same scale as the microphone: -60 to -10 dB as 0 to 1.
public enum VoiceLevel {
    /// Only the newest level counts, so a slow reader never falls behind the voice.
    public static func levels(of audio: AsyncStream<PlayedAudio>) -> AsyncStream<Float> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                for await piece in audio { continuation.yield(level(of: piece.samples)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func level(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let decibels = 20 * log10(max(vDSP.rootMeanSquare(samples), 1e-7))
        return min(max((decibels + 60) / 50, 0), 1)
    }
}
