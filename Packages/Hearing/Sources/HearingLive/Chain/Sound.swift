import Accelerate
import Foundation

/// Loudness of audio.
enum Sound {
    static func level(_ samples: some AccelerateBuffer<Float>) -> Float {
        samples.count == 0 ? 0 : vDSP.rootMeanSquare(samples)
    }

    /// The loudest 16 ms.
    static func peakLevel(_ samples: [Float]) -> Float {
        stride(from: 0, to: samples.count, by: 256).map { level(samples[$0..<min($0 + 256, samples.count)]) }.max() ?? 0
    }

    static func decibels(_ level: Float) -> Float { 20 * log10(max(level, 1e-7)) }

    /// 0 at -60 dBFS and below, 1 at -10 dBFS: from a quiet room to a loud voice.
    static func meter(_ samples: [Float]) -> Float {
        min(max((decibels(level(samples)) + 60) / 50, 0), 1)
    }
}
