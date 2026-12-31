import Downloads
import FluidAudio
import Foundation
import Hearing
import LocalRuntime

/// A kind of model Gallium has a runtime for. A new one is an entry in `all`: how to find it among the files of a
/// repository, and how to start it. From a repository only weights and data are ever used, never its scripts.
struct SpeechFormat: Sendable {
    /// One model found in a repository.
    struct Variant: Sendable {
        /// Its file or folder in the repository.
        let path: String
        /// Nil if only the repository says what it is.
        let name: String?
        let files: [ModelFile]
    }

    /// Kept in the list of added models, so it never changes.
    let id: String
    /// For people who look for a model that works.
    let name: String
    /// Runs in llama.cpp, which is downloaded along with it.
    var needsLlama = false
    /// The best one for most people first. Empty if there is none of this kind.
    let variants: @Sendable (RemoteRepository, HuggingFace) async throws -> [Variant]
    /// Gets the model folder, the files of this model and where they lie.
    let start: @Sendable (_ models: URL, _ files: [ModelFile], _ place: URL) async throws -> RunningRecognizer

    static let all = [parakeet, gguf]

    // MARK: Parakeet

    static let parakeet = SpeechFormat(
        id: "parakeet-coreml", name: "Parakeet TDT (Core ML)",
        variants: { repository, _ in
            ParakeetFiles.folders(in: repository.files).map { folder in
                Variant(
                    path: folder, name: folder.split(separator: "/").last.map(String.init),
                    files: ParakeetFiles.needed(from: repository.files, in: folder))
            }
        },
        start: { _, files, place in
            guard let folder = ParakeetFiles.folders(in: files).first else { throw CocoaError(.fileNoSuchFile) }
            let version = ParakeetFiles.version(of: files, in: folder)
            let recognizer = try await ParakeetRecognizer(folder: place.appending(path: folder), version: version)
            // The English one takes a German clip for English.
            return RunningRecognizer(recognizer: recognizer, usesClips: version != .v2)
        })

    // MARK: GGUF

    static let gguf = SpeechFormat(
        id: "speech-gguf", name: "GGUF + audio mmproj", needsLlama: true,
        variants: { repository, server in try await GGUFFiles.variants(in: repository, server) },
        start: { models, files, place in
            guard files.count == 2 else { throw CocoaError(.fileNoSuchFile) }
            return try await LlamaRecognizer.start(models: models, weights: files[0], ears: files[1], place: place)
        })

    // MARK: Everything else

    /// What a repository holds that Gallium cannot run, as people call it. Nil if nothing looks like a model.
    static func name(of files: [ModelFile]) -> String? {
        let paths = files.map { $0.path.lowercased() }
        func has(_ ending: String) -> Bool { paths.contains { $0.hasSuffix(ending) } }
        let kinds: [(name: String, isThere: Bool)] = [
            ("TinyASR (tzf)", has(".tzf") || has(".tzf.gz")),
            ("whisper.cpp (ggml)", paths.contains { $0.contains("ggml-") && $0.hasSuffix(".bin") }),
            ("GGUF (00001-of-...)", has(".gguf") && GGUFFiles.areOnlyParts(files)),
            ("GGUF", has(".gguf")),
            ("Core ML", paths.contains { $0.contains(".mlmodelc/") || $0.contains(".mlpackage/") }),
            ("NeMo", has(".nemo")),
            ("ONNX", has(".onnx")),
            ("Safetensors (Transformers, MLX)", has(".safetensors")),
            ("PyTorch", has(".pt") || has(".pth") || has("pytorch_model.bin")),
        ]
        return kinds.first(where: \.isThere)?.name
    }
}

/// The files FluidAudio looks for, in the root of a repository or in one folder for each model.
private enum ParakeetFiles {
    static let vocabulary = "parakeet_vocab.json"
    static let parts = ["Preprocessor.mlmodelc/", "Encoder.mlmodelc/", "Decoder.mlmodelc/"]
    /// The multilingual family has the first one, the English model only the second one.
    static let joints = ["JointDecisionv3.mlmodelc/", "JointDecision.mlmodelc/"]

    /// Each folder with a whole model, with a slash at its end; empty for the root.
    static func folders(in files: [ModelFile]) -> [String] {
        files.map(\.path).filter { $0 == vocabulary || $0.hasSuffix("/" + vocabulary) }
            .map { String($0.dropLast(vocabulary.count)) }
            .filter { folder in
                func has(_ part: String) -> Bool { files.contains { $0.path.hasPrefix(folder + part) } }
                return parts.allSatisfy(has) && joints.contains(where: has)
            }
    }

    static func needed(from files: [ModelFile], in folder: String) -> [ModelFile] {
        let all = parts + [joint(in: files, folder)]
        return files.filter { file in
            file.path == folder + vocabulary || all.contains { file.path.hasPrefix(folder + $0) }
        }
    }

    static func version(of files: [ModelFile], in folder: String) -> AsrModelVersion {
        // Everything trained further from version 3 is loaded the same way as Ultra.
        joint(in: files, folder) == joints[0] ? .ultra : .v2
    }

    private static func joint(in files: [ModelFile], _ folder: String) -> String {
        joints.first { joint in files.contains { $0.path.hasPrefix(folder + joint) } } ?? joints[0]
    }
}

/// The weights and, in a file of its own, the part that hears.
private enum GGUFFiles {
    /// The best first: smaller ones make more mistakes, larger ones are not better, only slower.
    private static let precisions = ["q8_0", "q6_k", "q5_k_m", "q5_k", "q4_k_m", "q4_k", "f16", "bf16"]
    private nonisolated(unsafe) static let isPart = /-\d{5}-of-\d{5}/
    /// Where a GGUF file says what it is; all of it lies within the first kilobytes.
    private static let beginning = 64 << 10

    static func variants(in repository: RemoteRepository, _ server: HuggingFace) async throws -> [SpeechFormat.Variant]
    {
        let all = repository.files.filter { $0.path.lowercased().hasSuffix(".gguf") }
        let ears = all.filter { isEar($0) }
        // Not the parts of a model that was cut in pieces, and not what was only needed to make it.
        let weights = all.filter { file in
            !isEar(file) && !file.path.contains(isPart) && !file.path.lowercased().contains("imatrix")
        }
        var known: [String: Bool] = [:]
        var found: [SpeechFormat.Variant] = []
        for file in weights.sorted(by: { rank($0) < rank($1) }) {
            guard let ear = ears.max(by: { fit($0, file) < fit($1, file) }) else { continue }
            if known[ear.path] == nil {
                let data = try await server.beginning(of: ear, in: repository, bytes: beginning)
                known[ear.path] = GGUFHeader(data)?.flags.contains("clip.has_audio_encoder") == true
            }
            guard known[ear.path] == true else { continue }
            let name = file.path.split(separator: "/").last.map { String($0.dropLast(".gguf".count)) }
            found.append(SpeechFormat.Variant(path: file.path, name: name, files: [file, ear]))
        }
        return found
    }

    /// Models that were cut in pieces cannot be used.
    static func areOnlyParts(_ files: [ModelFile]) -> Bool {
        files.allSatisfy { !$0.path.lowercased().hasSuffix(".gguf") || isEar($0) || $0.path.contains(isPart) }
    }

    private static func isEar(_ file: ModelFile) -> Bool { file.path.lowercased().contains("mmproj") }

    private static func precision(_ file: ModelFile) -> Int {
        let name = file.path.lowercased()
        // "bf16" ends with "f16".
        if name.contains("bf16") { return precisions.count - 1 }
        return precisions.firstIndex { name.contains($0) } ?? precisions.count
    }

    /// The larger model of two in the same precision comes first.
    private static func rank(_ file: ModelFile) -> (Int, Int) { (precision(file), -file.size) }

    /// A repository can hold several models. What belongs together begins alike; of those the one in the same precision.
    private static func fit(_ ear: ModelFile, _ weights: ModelFile) -> (Int, Int) {
        func plain(_ file: ModelFile) -> String {
            file.path.lowercased().replacing(/mmproj[-_.]?/, with: "")
        }
        let common = plain(ear).commonPrefix(with: plain(weights)).count
        return (precision(ear) == precision(weights) ? common + 100 : common, -precision(ear))
    }
}
