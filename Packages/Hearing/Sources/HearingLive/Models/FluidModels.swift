import Core
@preconcurrency import CoreML
import FluidAudio
import Foundation

/// Loads the models with FluidAudio, from the files `ModelStore` has checked.
actor FluidModels: HearingModelSource {
    private let store: ModelStore
    private var detector: SileroDetector?
    private var recognizer: ParakeetRecognizer?
    private var canceller: LocalVQECanceller?
    private var embedder: WeSpeakerEmbedder?

    init(store: ModelStore) {
        self.store = store
        // In debug builds FluidAudio would write recognized text to the console.
        AppLogger.mirrorsToConsole = false
        AppLogger.minimumLevel = .fault
    }

    func load(
        _ parts: Set<ModelPart>, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> HearingToolkit {
        let needed = parts.union([.detector, .recognizer])
        let ordered = ModelPart.allCases.filter(needed.contains)
        try await store.fetch(ordered.map(\.package), progress: progress)
        for part in ordered {
            try Task.checkCancellation()
            do {
                try await load(part)
            } catch {
                await store.removeDamaged(in: part.package)
                throw Problem.unavailable(service: ModelStore.service)
            }
        }
        guard let detector, let recognizer else { throw Problem.unavailable(service: ModelStore.service) }
        return HearingToolkit(detector: detector, recognizer: recognizer, canceller: canceller, embedder: embedder)
    }

    private func load(_ part: ModelPart) async throws {
        let folder = store.location(of: part.package)
        switch part {
        case .detector where detector == nil:
            detector = SileroDetector(
                model: try await Self.model(folder, ModelNames.VAD.sileroVadFile, .cpuAndNeuralEngine))
        case .recognizer where recognizer == nil:
            recognizer = try await ParakeetRecognizer(folder: folder)
        case .canceller where canceller == nil:
            let config = LocalVqeConfig(variant: .v13, chunk: .realtime16ms)
            let name = ModelNames.LocalVQE.modelFile(variant: config.variant, chunk: config.chunk)
            let model = try await Self.model(folder, name, config.computeUnits)
            canceller = LocalVQECanceller(
                stream: try await LocalVqeManager(config: config, model: model).makeStream())
        case .embedder where embedder == nil:
            embedder = try WeSpeakerEmbedder(
                model: try await Self.model(folder, ModelNames.Diarizer.embeddingFile, .all))
        default: break
        }
    }

    private static func model(_ folder: URL, _ name: String, _ units: MLComputeUnits) async throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        return try await MLModel.load(contentsOf: folder.appending(path: name), configuration: configuration)
    }
}

/// Silero.
private actor SileroDetector: SpeechDetector {
    private let manager: VadManager
    private var state = VadStreamState.initial()

    init(model: MLModel) {
        manager = VadManager(vadModel: model)
    }

    func probability(of block: [Float]) async throws -> Float {
        let result = try await manager.processStreamingChunk(block, state: state)
        state = result.state
        return result.probability
    }

    func reset() { state = .initial() }
}

/// Parakeet TDT 0.6B v3.
private actor ParakeetRecognizer: SpeechRecognizer {
    private static let shortest = HearingRules.sampleRate

    private let manager: AsrManager
    /// Keeps what was already decoded of speech longer than 15 s.
    private var reuse: (speech: UUID, context: BatchWindowReuseContext)?

    init(folder: URL) async throws {
        // The first time the Neural Engine prepares the model for many seconds, too long for a shared thread.
        let models = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try AsrModels.loadLocal(from: folder) })
            }
        }
        manager = AsrManager(models: models)
    }

    func text(of audio: [Float], speech: UUID) async throws -> String {
        if reuse?.speech != speech { reuse = (speech, BatchWindowReuseContext()) }
        var state = TdtDecoderState.make()
        let padding = [Float](repeating: 0, count: max(0, Self.shortest - audio.count))
        return try await manager.transcribe(audio + padding, decoderState: &state, reuse: reuse?.context).text
    }
}

/// LocalVQE 1.3 in steps of 16 ms.
private struct LocalVQECanceller: EchoCanceller {
    let stream: LocalVqeStream

    func cancel(microphone: [Float], reference: [Float]) async throws -> [Float] {
        try await stream.enhance(mic: microphone, reference: reference)
    }

    func finish() async throws -> [Float] { try await stream.flush() }
}

/// WeSpeaker ResNet34-LM.
private actor WeSpeakerEmbedder: VoiceEmbedder {
    private let extractor: EmbeddingExtractor
    private let mask: [Float]

    init(model: MLModel) throws {
        // One entry per frame; all of them count, because the audio holds only speech.
        guard let frames = model.modelDescription.inputDescriptionsByName["mask"]?.multiArrayConstraint?.shape.last
        else { throw Problem.unavailable(service: ModelStore.service) }
        mask = [Float](repeating: 1, count: frames.intValue)
        extractor = EmbeddingExtractor(embeddingModel: model)
    }

    func embedding(of speech: [Float]) throws -> [Float] {
        try extractor.getEmbeddings(audio: speech, masks: [mask]).first ?? []
    }
}
