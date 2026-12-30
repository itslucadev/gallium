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

/// One model that can be chosen: what to show, what to download and how to start it.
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

    /// What Gallium offers. A new one is an entry here, its note in the String Catalog and its license in
    /// `ModelNotice`. Only models that were measured and know German and English belong here (ADR 0012). Others can be
    /// added by the user (ADR 0013).
    static let all = [
        standard,
        SpeechEngine(id: "parakeet-ultra", name: "Parakeet Ultra", languages: 25, .parakeetUltra, .parakeet),
    ]

    /// One the user added. Nil if this version of Gallium does not know its format.
    init?(_ added: AddedModel, _ formats: [SpeechFormat]) {
        guard let format = formats.first(where: { $0.id == added.format }) else { return nil }
        self.init(
            id: added.id, name: added.name, added.package, format,
            origin: SpeechModel.Origin(repository: added.repository, license: added.license))
    }

    private init(
        id: String, name: String, languages: Int? = nil, _ package: ModelPackage, _ format: SpeechFormat,
        origin: SpeechModel.Origin? = nil
    ) {
        let size = package.size + (format.needsLlama ? LlamaProgram.package.size : 0)
        self.init(
            model: SpeechModel(id: id, name: name, size: size, languages: languages, origin: origin),
            package: package, needsLlama: format.needsLlama
        ) { try await format.start($0, package.files, $1) }
    }

    init(
        model: SpeechModel, package: ModelPackage, needsLlama: Bool = false,
        start: @escaping @Sendable (_ models: URL, _ files: URL) async throws -> RunningRecognizer
    ) {
        self.model = model
        self.package = package
        self.needsLlama = needsLlama
        self.start = start
    }
}
