import Core
import Foundation
import Hearing

/// Lets a model that nobody at Gallium knows understand something before it is used: silence, and a sentence of a
/// system voice in memory. Nothing is audible. It finds out whether the model works at all, not how good it is.
struct SpeechTrial: Sendable {
    /// Makes the sentences. Only when they are needed.
    var clips: @Sendable () -> any LanguageClips = { SystemVoiceClips() }
    /// What the clips say, in the same order.
    var said = SystemVoiceClips.sentences.map(\.1)
    /// For one answer. The Neural Engine may still be preparing the model.
    var patience = Duration.seconds(20)
    /// The system voices may be missing.
    var patienceForClips = Duration.seconds(10)

    func run(_ recognizer: any SpeechRecognizer) async throws {
        let silence = [Float](repeating: 0, count: HearingRules.sampleRate)
        let nothing = try await text(of: silence, recognizer)
        // More than anybody says in a second: it talks by itself.
        guard nothing.count < 60 else { throw Problem.unavailable(service: ModelPart.service) }
        let sentences = await sentences()
        guard !sentences.isEmpty else { return }
        // A model for one language is not expected to understand another one.
        for (sentence, said) in zip(sentences, said) {
            let heard = Self.words(try await text(of: sentence, recognizer))
            let words = Self.words(said)
            // Some models answer what they hear instead of writing it down. Gallium would act on words nobody said.
            if 2 * words.intersection(heard).count >= words.count { return }
        }
        throw Problem.unavailable(service: ModelPart.service)
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.map(String.init))
    }

    private func text(of audio: [Float], _ recognizer: any SpeechRecognizer) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await recognizer.text(of: audio, speech: UUID()) }
            group.addTask {
                try await Task.sleep(for: patience)
                throw Problem.unavailable(service: ModelPart.service)
            }
            defer { group.cancelAll() }
            return try await group.next() ?? ""
        }
    }

    private func sentences() async -> [[Float]] {
        let clips = clips()
        let end = ContinuousClock.now + patienceForClips
        while ContinuousClock.now < end {
            let ready = await clips.ready()
            if !ready.isEmpty { return ready }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return []
    }
}
