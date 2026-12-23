import AVFAudio
import Core
import NaturalLanguage
import Voice

/// The voices of macOS, rendered to memory: they go through the same player as everything else.
struct SystemSpeech: Sendable {
    /// Turns text into sound. Tests put their own in.
    typealias Renderer = @Sendable (_ text: String, _ voice: AVSpeechSynthesisVoice?) async -> AsyncStream<[Float]>

    /// Rendering is much faster than speaking. If nothing comes for this long, nothing will.
    private static let limit = Duration.seconds(10)

    /// A renderer for each answer.
    var renderer: @Sendable () async -> Renderer = {
        let speaker = await Speaker()
        return { await speaker.render($0, voice: $1) }
    }

    /// Speaks the transcript from `progress` on.
    func speak(
        _ transcript: Transcript, on track: Track, voice id: String?, language: Locale.Language?,
        from progress: Progress = Progress()
    ) async throws {
        let render = await renderer()
        // Finding a voice takes a moment, so it is done once for each language.
        var found: (language: Locale.Language?, voice: AVSpeechSynthesisVoice?)?
        var index = progress.sentence
        for await sentence in transcript.sentences(from: index) {
            let text = index == progress.sentence ? progress.rest(of: sentence) : sentence.spoken
            let spoken = language ?? Self.language(of: transcript.text)
            if found == nil || found?.language != spoken { found = (spoken, await Self.findVoice(id, for: spoken)) }
            let voice = found?.voice
            if text.contains(where: { $0.isLetter || $0.isNumber }) {
                try await withTimeout(Self.limit) {
                    for await samples in await render(text, voice) { track.play(samples) }
                }
            }
            try Task.checkCancellation()
            track.mark(index)
            index += 1
        }
        try Task.checkCancellation()
    }

    private func withTimeout(_ limit: Duration, _ work: @escaping @Sendable () async -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw Problem.unexpected(detail: "system voice did not answer")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    // MARK: Voices

    /// Asking macOS for its voices blocks for up to 200 ms, too long for the threads that all tasks share.
    private static func offPool<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
        }
    }

    static func findVoices() async -> [SpokenVoice] { await offPool { voices() } }

    private static func findVoice(_ id: String?, for language: Locale.Language?) async -> AVSpeechSynthesisVoice? {
        await offPool { voice(id, for: language) }
    }

    /// Installed voices without the joke ones, the best first.
    static func voices() -> [SpokenVoice] {
        installed().map { voice in
            SpokenVoice(
                id: .system(id: voice.identifier), name: voice.name,
                languages: [Locale.Language(identifier: voice.language)])
        }
    }

    private static func installed() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }

    /// The chosen voice if it speaks the language, otherwise the best one that does.
    static func voice(_ id: String?, for language: Locale.Language?) -> AVSpeechSynthesisVoice? {
        let chosen = id.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        guard let code = language?.languageCode?.identifier else { return chosen }
        func speaks(_ voice: AVSpeechSynthesisVoice) -> Bool {
            Locale.Language(identifier: voice.language).languageCode?.identifier == code
        }
        if let chosen, speaks(chosen) { return chosen }
        // A downloaded voice sounds better than the one macOS picks.
        if let best = installed().first(where: speaks), best.quality != .default { return best }
        return AVSpeechSynthesisVoice(language: language?.maximalIdentifier ?? code)
            ?? AVSpeechSynthesisVoice(language: code) ?? chosen
    }

    static func language(of text: String) -> Locale.Language? {
        NLLanguageRecognizer.dominantLanguage(for: text).map { Locale.Language(identifier: $0.rawValue) }
    }
}

/// Owns the synthesizer of one answer. It reports on the main thread.
@MainActor
private final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()

    /// Ends after the last sample, or when the reader is cancelled.
    func render(_ text: String, voice: AVSpeechSynthesisVoice?) -> AsyncStream<[Float]> {
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        continuation.onTermination = { [weak self] end in
            guard case .cancelled = end else { return }
            Task { @MainActor in self?.synthesizer.stopSpeaking(at: .immediate) }
        }
        nonisolated(unsafe) var resampler: Resampler?
        synthesizer.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer else { return }
            // An empty buffer is the end; it can come twice.
            guard buffer.frameLength > 0 else {
                if let rest = resampler?.convert(nil) { continuation.yield(rest) }
                resampler = nil
                continuation.finish()
                return
            }
            if resampler == nil { resampler = Resampler(from: buffer.format) }
            if let samples = resampler?.convert(buffer) { continuation.yield(samples) }
        }
        return stream
    }
}
