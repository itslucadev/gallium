/// Understands short commands. Alone they are too little for the recognizer to notice which language it hears.
enum ShortSpeech {
    /// Hears it alone and after each clip, and takes what the recognizer is surest of. What it understands without help
    /// wins if it is as sure of it, and nothing stays nothing: a clip must not put words into a noise.
    /// - Parameter patience: How long the clips may take together. On a busy Mac the first text has to do.
    static func text(
        of audio: [Float], after clips: [[Float]], with recognizer: any SpeechRecognizer, patience: Duration
    ) async throws -> String {
        let clock = ContinuousClock()
        var last = clock.now
        let alone = try await recognizer.recognition(of: audio, after: nil)
        guard alone.hasWords else { return alone.text }

        let began = clock.now
        var best = alone
        var took = last.duration(to: began)
        for (index, clip) in clips.enumerated() {
            last = clock.now
            // All clips or none, because one alone would pull everything towards its language.
            guard began.duration(to: last) + took * (clips.count - index) <= patience else {
                HearingLog.clipsLeftOut(after: began.duration(to: last), each: took)
                return alone.text
            }
            // They only help, so one that fails changes nothing.
            let other = try? await recognizer.recognition(of: audio, after: clip)
            took = last.duration(to: clock.now)
            if let other, other.hasWords, other.confidence > best.confidence { best = other }
        }
        return best.text
    }
}
