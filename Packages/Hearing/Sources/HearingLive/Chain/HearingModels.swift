import Foundation

/// The models behind small protocols, so that the chain can be tested without them. All audio is 16 kHz.
protocol SpeechDetector: Sendable {
    /// The probability of speech in the next block of `SpeechBlock.size` samples. Blocks follow each other.
    func probability(of block: [Float]) async throws -> Float
    /// Before audio that does not follow the last block.
    func reset() async
}

enum SpeechBlock {
    static let size = 4_096
}

protocol EchoCanceller: Sendable {
    /// Takes whole hops of 256 samples and gives back as many, except 256 fewer after a pause.
    func cancel(microphone: [Float], reference: [Float]) async throws -> [Float]
    /// The 256 samples still inside. The next call begins afresh.
    func finish() async throws -> [Float]
}

protocol VoiceEmbedder: Sendable {
    /// A direction that is similar for the same voice. Not normalized.
    func embedding(of speech: [Float]) async throws -> [Float]
}

protocol SpeechRecognizer: Sendable {
    /// - Parameter speech: Identifies the utterance, whose audio only grows from call to call.
    func text(of audio: [Float], speech: UUID) async throws -> String
}

enum ModelPart: CaseIterable, Sendable {
    case detector, recognizer, canceller, embedder
}

/// The loaded models. A part that was not asked for may be missing.
struct HearingToolkit: Sendable {
    var detector: any SpeechDetector
    var recognizer: any SpeechRecognizer
    var canceller: (any EchoCanceller)?
    var embedder: (any VoiceEmbedder)?
}

protocol HearingModelSource: Sendable {
    /// Downloads what is missing and loads it. Fast if all of it is loaded. Throws a `Problem`.
    func load(
        _ parts: Set<ModelPart>, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> HearingToolkit
}
