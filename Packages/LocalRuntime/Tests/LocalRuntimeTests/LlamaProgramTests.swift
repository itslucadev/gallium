import Core
import Downloads
import Foundation
import Testing

@testable import LocalRuntime

@Suite struct LlamaProgramTests {
    private let folder = URL.temporaryDirectory.appending(path: "llama-\(UUID().uuidString)")
    private var program: LlamaProgram { LlamaProgram(folder: folder, service: "test") }
    private var archive: URL {
        ModelStore(folder: folder, service: "test").location(of: LlamaProgram.package)
            .appending(path: LlamaProgram.package.files[0].path)
    }

    /// The size is right, the content is not. It takes no room.
    private func putArchive() throws {
        try FileManager.default.createDirectory(
            at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: archive)
        let handle = try FileHandle(forWritingTo: archive)
        try handle.truncate(atOffset: UInt64(LlamaProgram.package.size))
        try handle.close()
    }

    @Test func staysWhileAModelNeedsIt() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try putArchive()
        let model = folder.appending(path: "somebody--model/weights.gguf")
        try FileManager.default.createDirectory(
            at: model.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("model".utf8).write(to: model)
        try await program.removeIfUnused()
        #expect(program.isComplete)
        try FileManager.default.removeItem(at: model)
        try await program.removeIfUnused()
        #expect(!program.isComplete)
    }

    @Test func aChangedArchiveIsNeverUnpacked() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try putArchive()
        await #expect(throws: Problem.unavailable(service: "test")) { try await program.program() }
        #expect(!program.isComplete)
    }
}
