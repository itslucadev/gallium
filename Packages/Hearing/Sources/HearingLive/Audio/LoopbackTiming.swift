import Accelerate
import Foundation

/// How long after the recorded sound of the Mac its echo reaches the microphone. For the live test: ADR 0002 needs
/// this to be positive after `HearingRules.referenceLead` is added.
package enum LoopbackTiming {
    package struct Result: Sendable {
        /// Milliseconds; negative if the microphone hears it first.
        package let delay: Double
        /// 0 to 1. Below about 0.1 there was no clear echo.
        package let clarity: Float
        /// Loudness of the microphone in dBFS.
        package let level: Float
        /// Whether the recorded sound of the Mac was more than silence.
        package let heardSystemAudio: Bool
    }

    /// Opens microphone and tap while something plays on the speakers.
    package static func measure(seconds: Double) async throws -> Result {
        let capture = try CoreAudioSystem().open(withReference: true)
        defer { capture.close() }
        var (microphone, reference): ([Float], [Float]) = ([], [])
        var resamplers: (Resampler, Resampler)?
        for await piece in capture.audio {
            if resamplers == nil, let a = Resampler(from: piece.sampleRate), let b = Resampler(from: piece.sampleRate) {
                resamplers = (a, b)
            }
            let silence = [Float](repeating: 0, count: piece.microphone.count)
            microphone += resamplers?.0.resample(piece.microphone) ?? []
            reference += resamplers?.1.resample(piece.reference ?? silence) ?? []
            if Double(microphone.count) >= seconds * Double(HearingRules.sampleRate) { break }
        }
        let (delay, clarity) = delay(of: microphone, after: reference)
        return Result(
            delay: Double(delay) / 16, clarity: clarity, level: Sound.decibels(Sound.level(microphone)),
            heardSystemAudio: reference.contains { $0 != 0 })
    }

    /// The shift with the strongest correlation, from -100 to 400 ms, in samples at 16 kHz.
    static func delay(of microphone: [Float], after reference: [Float]) -> (samples: Int, clarity: Float) {
        let (before, after) = (1_600, 6_400)
        let count = min(microphone.count, reference.count) - 2 * after
        guard count > 0 else { return (0, 0) }
        let part = reference[after..<after + count]
        let energy = vDSP.sumOfSquares(part)
        var best = (samples: 0, clarity: Float(0))
        for shift in -before...after {
            let other = microphone[after + shift..<after + shift + count]
            let scale = (energy * vDSP.sumOfSquares(other)).squareRoot()
            let clarity = scale > 0 ? abs(vDSP.dot(part, other)) / scale : 0
            if clarity > best.clarity { best = (shift, clarity) }
        }
        return best
    }
}
