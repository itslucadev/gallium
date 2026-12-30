import Core
import Downloads
import Foundation
import LocalRuntime

/// The files of the model and of the program that runs it. Downloaded on demand, never part of the app.
struct LocalModelFiles: Sendable {
    static let service = "local model"

    static let model = ModelPackage(
        repository: "kareemgameel/Swooplet-Omni-2B", revision: "0f8d064e60c59f5667f71f74227ac145b0d3e4b9",
        files: [
            ModelFile(
                path: "Swooplet-Omni-2B.Q4_K_M.gguf", size: 1_099_635_040,
                sha256: "87e863020ea6678a1ad8ff6458591e38930f008ce353d1fdbed2e1b8b9c2e05b")
        ])

    static let runtime = LlamaProgram.package

    let store: ModelStore
    private let llama: LlamaProgram

    init(folder: URL) {
        store = ModelStore(folder: folder, service: Self.service)
        llama = LlamaProgram(folder: folder, service: Self.service)
    }

    var weights: URL { store.location(of: Self.model).appending(path: Self.model.files[0].path) }
    var isComplete: Bool { store.isComplete(Self.model) && llama.isComplete }

    func fetch(progress: @Sendable (Double) -> Void) async throws {
        try await store.fetch([Self.model], progress: progress)
        // Afterwards: with the weights in the folder nobody deletes it any more.
        try await llama.fetch()
    }

    func remove() async throws {
        try await store.remove(Self.model)
        try await llama.removeIfUnused()
    }

    /// Throws and deletes the weights if they are not what was downloaded. Takes about a second.
    func checkWeights() async throws {
        guard try ModelStore.checksum(of: weights) == Self.model.files[0].sha256 else {
            await store.removeDamaged(in: Self.model)
            throw Problem.unavailable(service: Self.service)
        }
    }

    func program() async throws -> URL { try await llama.program() }
}
