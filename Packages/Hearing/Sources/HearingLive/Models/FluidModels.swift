import Core
@preconcurrency import CoreML
import Downloads
import FluidAudio
import Foundation

/// Loads the models with FluidAudio, from the files `ModelStore` has checked.
actor FluidModels: HearingModelSource {
    private let store: ModelStore
    private let speech: LiveSpeechModels
    private var detector: SileroDetector?
    private var canceller: LocalVQECanceller?
    private var embedder: WeSpeakerEmbedder?
    private var clips: SystemVoiceClips?

    init(folder: URL, speech: LiveSpeechModels) {
        store = ModelStore(folder: folder, service: ModelPart.service)
        self.speech = speech
        // In debug builds FluidAudio would write recognized text to the console.
        AppLogger.mirrorsToConsole = false
        AppLogger.minimumLevel = .fault
    }

    func load(
        _ parts: Set<ModelPart>, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> HearingToolkit {
        let needed = parts.union([.detector, .recognizer])
        let ordered = ModelPart.allCases.filter(needed.contains)
        let recognition = await speech.package
        try await store.fetch(ordered.map { $0 == .recognizer ? recognition : $0.package }, progress: progress)
        for part in ordered where part != .recognizer {
            try Task.checkCancellation()
            do {
                try await load(part)
            } catch {
                await store.removeDamaged(in: part.package)
                throw Problem.unavailable(service: ModelPart.service)
            }
        }
        let recognizer = try await speech.loaded()
        guard let detector else { throw Problem.unavailable(service: ModelPart.service) }
        let clips = clips ?? SystemVoiceClips()
        self.clips = clips
        return HearingToolkit(
            detector: detector, recognizer: recognizer, canceller: canceller, embedder: embedder,
            clips: ClipsWhereNeeded(clips: clips, recognizer: recognizer))
    }

    private func load(_ part: ModelPart) async throws {
        let folder = store.location(of: part.package)
        switch part {
        case .detector where detector == nil:
            detector = SileroDetector(
                model: try await Self.model(folder, ModelNames.VAD.sileroVadFile, .cpuAndNeuralEngine))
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
        else { throw Problem.unavailable(service: ModelPart.service) }
        mask = [Float](repeating: 1, count: frames.intValue)
        extractor = EmbeddingExtractor(embeddingModel: model)
    }

    func embedding(of speech: [Float]) throws -> [Float] {
        try extractor.getEmbeddings(audio: speech, masks: [mask]).first ?? []
    }
}
