import AVFAudio

/// Turns sound of any format into the samples the player needs. For one continuous sound.
final class Resampler {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat

    init?(from source: AVAudioFormat) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: PlaybackQueue.sampleRate, channels: 1),
            let converter = AVAudioConverter(from: source, to: format)
        else { return nil }
        self.format = format
        self.converter = converter
    }

    /// Nil as input ends the sound and returns what the converter still holds.
    func convert(_ input: AVAudioPCMBuffer?) -> [Float] {
        let length = Double(input?.frameLength ?? 0) * format.sampleRate / converter.inputFormat.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length) + 1_024) else {
            return []
        }
        nonisolated(unsafe) var next = input
        let isLast = input == nil
        var samples: [Float] = []
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, status in
                defer { next = nil }
                status.pointee = next != nil ? .haveData : isLast ? .endOfStream : .noDataNow
                return next
            }
            if let channel = output.floatChannelData?[0] {
                samples += UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
            }
            guard status == .haveData, output.frameLength > 0 else { return samples }
        }
    }

    /// A whole audio file.
    static func samples(of file: AVAudioFile) throws -> [Float] {
        guard let resampler = Resampler(from: file.processingFormat),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: buffer)
        return resampler.convert(buffer) + resampler.convert(nil)
    }
}
