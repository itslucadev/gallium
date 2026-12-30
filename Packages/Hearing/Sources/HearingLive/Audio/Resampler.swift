import AVFoundation

/// Brings a stream of audio to 16 kHz. Two of these delay equally, so microphone and reference stay together.
final class Resampler {
    private let converter: AVAudioConverter
    private let input: AVAudioFormat
    private let output: AVAudioFormat

    init?(from rate: Double) {
        guard rate > 0,
            let input = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
            let output = AVAudioFormat(standardFormatWithSampleRate: Double(HearingRules.sampleRate), channels: 1),
            let converter = AVAudioConverter(from: input, to: output)
        else { return nil }
        converter.primeMethod = .none
        (self.input, self.output, self.converter) = (input, output, converter)
    }

    func resample(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return [] }
        if input.sampleRate == output.sampleRate { return samples }
        let ratio = output.sampleRate / input.sampleRate
        guard let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)),
            let result = AVAudioPCMBuffer(
                pcmFormat: output, frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64),
            let target = source.floatChannelData?[0]
        else { return [] }
        source.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { target.update(from: $0.baseAddress!, count: samples.count) }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = source
        converter.convert(to: result, error: nil) { _, status in
            status.pointee = next == nil ? .noDataNow : .haveData
            defer { next = nil }
            return next
        }
        return result.floatChannelData.map {
            Array(UnsafeBufferPointer(start: $0[0], count: Int(result.frameLength)))
        } ?? []
    }
}
