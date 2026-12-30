import AVFoundation
import Foundation

/// The clips, spoken by the voices of this Mac. They are made anew after every start, without a sound, and only kept in
/// memory: the license of macOS does not allow Gallium to bring recordings of these voices along.
actor SystemVoiceClips: LanguageClips {
    /// Never shown or heard.
    private static let sentences = [
        ("de-DE", "Ich sage dir jetzt, was du für mich tun sollst."),
        ("en-US", "I will tell you now what you should do for me."),
    ]

    private var clips: [[Float]] = []

    init() {
        Task(priority: .utility) { await make() }
    }

    func ready() -> [[Float]] { clips }

    /// Both or none: a clip in one language alone would pull everything towards it.
    private func make() async {
        var made: [[Float]] = []
        for (language, sentence) in Self.sentences {
            guard let clip = await Self.speak(sentence, in: language) else { return }
            made.append(clip)
        }
        clips = made
    }

    private static func speak(_ sentence: String, in language: String) async -> [Float]? {
        guard let voice = AVSpeechSynthesisVoice(language: language) else { return nil }
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = voice
        let synthesizer = AVSpeechSynthesizer()
        let (pieces, continuation) = AsyncStream<(rate: Double, audio: [Float])>.makeStream()
        synthesizer.write(utterance) { @Sendable buffer in
            guard let piece = (buffer as? AVAudioPCMBuffer).flatMap(samples), !piece.isEmpty else {
                continuation.finish()
                return
            }
            continuation.yield((buffer.format.sampleRate, piece))
        }
        var rate = 0.0
        var audio: [Float] = []
        for await piece in pieces {
            rate = piece.rate
            audio += piece.audio
        }
        // It would stop when nobody holds it any more.
        withExtendedLifetime(synthesizer) {}
        guard !audio.isEmpty, let resampler = Resampler(from: rate) else { return nil }
        return resampler.resample(audio)
    }

    /// Voices deliver one of two formats.
    private static func samples(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        let count = Int(buffer.frameLength)
        if let data = buffer.floatChannelData { return Array(UnsafeBufferPointer(start: data[0], count: count)) }
        return buffer.int16ChannelData.map { data in
            UnsafeBufferPointer(start: data[0], count: count).map { Float($0) / 32_768 }
        }
    }
}
