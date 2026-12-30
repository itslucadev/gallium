import Core
import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import Downloads

/// A server that can lose the connection, send wrong data or ignore where a download should go on.
private final class FakeTransport: ModelTransport {
    struct Behavior {
        var breaksAfter: Int?
        var ignoresOffset = false
        var problem: Problem?
    }

    let content: [String: Data]
    let behavior = Mutex(Behavior())
    let offsets = Mutex<[Int]>([])

    init(_ content: [String: Data]) { self.content = content }

    func open(_ url: URL, from offset: Int) async throws -> ModelResponse {
        let behavior = behavior.withLock { $0 }
        if let problem = behavior.problem { throw problem }
        offsets.withLock { $0.append(offset) }
        let data = content[url.lastPathComponent] ?? Data()
        let rest = data.dropFirst(behavior.ignoresOffset ? 0 : offset)
        let (chunks, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        var sent = 0
        for start in stride(from: rest.startIndex, to: rest.endIndex, by: 100) {
            if let limit = behavior.breaksAfter, sent >= limit {
                continuation.finish(throwing: Problem.offline)
                break
            }
            let chunk = rest[start..<min(start + 100, rest.endIndex)]
            continuation.yield(chunk)
            sent += chunk.count
        }
        continuation.finish()
        return ModelResponse(continuesAtOffset: !behavior.ignoresOffset && offset > 0, chunks: chunks)
    }
}

@Suite struct ModelStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "downloads-\(UUID().uuidString)")
    private let weights = Data((0..<1_000).map { UInt8($0 % 251) })
    private let words = Data("words".utf8)

    private var package: ModelPackage {
        func file(_ path: String, _ data: Data) -> ModelFile {
            ModelFile(
                path: path, size: data.count,
                sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        return ModelPackage(
            repository: "test/model", revision: "1", files: [file("a/weights", weights), file("words", words)])
    }

    private func transport() -> FakeTransport { FakeTransport(["weights": weights, "words": words]) }

    @Test func downloadsChecksAndReportsProgress() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let transport = transport()
        let store = ModelStore(folder: folder, service: "models", transport: transport)
        let progress = Mutex<[Double]>([])
        #expect(!store.isComplete(package))
        try await store.fetch([package]) { value in progress.withLock { $0.append(value) } }
        #expect(store.isComplete(package))
        #expect(try Data(contentsOf: store.location(of: package).appending(path: "a/weights")) == weights)
        let values = progress.withLock { $0 }
        #expect(values == values.sorted() && values.first == 0 && values.last == 1)

        // Nothing is asked for twice, so it works without network from now on.
        transport.behavior.withLock { $0.problem = .offline }
        try await store.fetch([package]) { _ in }
    }

    @Test func goesOnWhereItStopped() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let transport = transport()
        transport.behavior.withLock { $0.breaksAfter = 400 }
        await #expect(throws: Problem.offline) {
            try await ModelStore(folder: folder, service: "models", transport: transport).fetch([package]) { _ in }
        }
        transport.behavior.withLock { $0.breaksAfter = nil }
        let store = ModelStore(folder: folder, service: "models", transport: transport)
        let first = Mutex<Double?>(nil)
        try await store.fetch([package]) { value in first.withLock { $0 = $0 ?? value } }
        #expect(transport.offsets.withLock { $0 } == [0, 400, 0])
        #expect(store.isComplete(package))
        #expect(first.withLock { $0 ?? 0 } > 0.3)
    }

    @Test func aServerThatStartsOverIsNoProblem() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let transport = transport()
        transport.behavior.withLock { $0.breaksAfter = 400 }
        let store = ModelStore(folder: folder, service: "models", transport: transport)
        try? await store.fetch([package]) { _ in }
        transport.behavior.withLock { $0 = .init(ignoresOffset: true) }
        try await store.fetch([package]) { _ in }
        #expect(try Data(contentsOf: store.location(of: package).appending(path: "a/weights")) == weights)
    }

    @Test func wrongDataNeverArrivesAtItsPlace() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let transport = FakeTransport(["weights": Data(repeating: 1, count: 1_000), "words": words])
        let store = ModelStore(folder: folder, service: "models", transport: transport)
        await #expect(throws: Problem.unavailable(service: "models")) {
            try await store.fetch([package]) { _ in }
        }
        #expect(!store.isComplete(package))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Partial").path)
        #expect(left.isEmpty)
    }

    @Test func removesWhatWasDamagedLater() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ModelStore(folder: folder, service: "models", transport: transport())
        try await store.fetch([package]) { _ in }
        let file = store.location(of: package).appending(path: "a/weights")
        try Data(repeating: 7, count: weights.count).write(to: file)
        #expect(store.isComplete(package))
        await store.removeDamaged(in: package)
        #expect(!store.isComplete(package))
        #expect(FileManager.default.fileExists(atPath: store.location(of: package).appending(path: "words").path))
    }

    @Test func whatIsRemovedLeavesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let transport = transport()
        let store = ModelStore(folder: folder, service: "models", transport: transport)
        try await store.fetch([package]) { _ in }
        try await store.remove(package)
        #expect(!store.isComplete(package))
        transport.behavior.withLock { $0.breaksAfter = 400 }
        try? await store.fetch([package]) { _ in }
        try await store.remove(package)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Partial").path).isEmpty)
    }

    @Test func addressesNameTheRevision() {
        let file = ModelFile(path: "a.gz", size: 1, sha256: "")
        let release = ModelPackage(from: .gitHubRelease, repository: "o/r", revision: "b1", files: [file])
        #expect(release.url(of: file).absoluteString == "https://github.com/o/r/releases/download/b1/a.gz")
        #expect(package.url(of: file).absoluteString == "https://huggingface.co/test/model/resolve/1/a.gz")
    }
}
