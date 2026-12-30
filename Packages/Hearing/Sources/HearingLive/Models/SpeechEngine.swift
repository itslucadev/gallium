import Downloads
import Foundation
import Hearing
import LocalRuntime

/// A recognizer in memory.
struct RunningRecognizer: Sendable {
    let recognizer: any SpeechRecognizer
    /// Whether it understands short speech better after a clip, see `ShortSpeech`.
    var usesClips = false
    var stop: @Sendable () async -> Void = {}
}

/// One model that can be chosen: what to show, what to download and how to start it. A new one is an entry in `all`,
/// its note in the String Catalog and its license in `ModelNotice`. Only models that were measured and know German and
/// English belong here (ADR 0012).
struct SpeechEngine: Sendable {
    let model: SpeechModel
    let package: ModelPackage
    /// Runs in llama.cpp, which is downloaded along with it.
    var needsLlama = false
    /// Gets the model folder and the one with the files of this model.
    let start: @Sendable (_ models: URL, _ files: URL) async throws -> RunningRecognizer

    static let standard = SpeechEngine(
        model: SpeechModel(
            id: "parakeet-v3", name: "Parakeet v3", size: ModelPackage.recognition.size, languages: 25),
        package: .recognition
    ) { _, files in
        RunningRecognizer(recognizer: try await ParakeetRecognizer(folder: files, version: .v3), usesClips: true)
    }

    static let all = [
        standard,
        SpeechEngine(
            model: SpeechModel(
                id: "parakeet-ultra", name: "Parakeet Ultra", size: ModelPackage.parakeetUltra.size, languages: 25),
            package: .parakeetUltra
        ) { _, files in
            RunningRecognizer(recognizer: try await ParakeetRecognizer(folder: files, version: .ultra), usesClips: true)
        },
        SpeechEngine(
            model: SpeechModel(
                id: "qwen3-asr-1.7b", name: "Qwen3-ASR 1.7B",
                size: ModelPackage.qwen.size + LlamaProgram.package.size, languages: 30),
            package: .qwen, needsLlama: true
        ) { models, files in
            try await QwenRecognizer.start(models: models, files: files)
        },
    ]
}
