import Core
import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import Downloads

/// Answers every request with the same data or status.
private struct OneAnswer: ModelTransport {
    var data = Data()
    var status: Int?
    var cancel: @Sendable () -> Void = {}

    func open(_ url: URL, from offset: Int) async throws -> ModelResponse {
        if let status { throw HTTPStatus(code: status) }
        let (chunks, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        continuation.yield(data)
        continuation.finish()
        return ModelResponse(continuesAtOffset: false, chunks: chunks, cancel: cancel)
    }
}

@Suite struct ModelAddressTests {
    @Test(arguments: [
        "owner/name", " https://huggingface.co/owner/name ", "huggingface.co/owner/name",
        "https://www.huggingface.co/owner/name/", "https://huggingface.co/owner/name?library=x#files",
        "HTTPS://HuggingFace.co/owner/name", "https://huggingface.co/owner/name/tree/main",
        "https://huggingface.co/owner/name/discussions/3",
    ])
    func namesARepository(_ text: String) throws {
        let address = try ModelAddress(text)
        #expect(address.repository == "owner/name" && address.revision == "main" && address.path == nil)
    }

    @Test func namesAFolderOrFile() throws {
        let file = try ModelAddress("https://huggingface.co/owner/name/blob/v1.0/a%20b/model-Q8_0.gguf")
        #expect(file.revision == "v1.0" && file.path == "a b/model-Q8_0.gguf")
        let link = try ModelAddress("https://huggingface.co/owner/name/resolve/main/model.gguf?download=true")
        #expect(link.path == "model.gguf")
        let change = try ModelAddress("https://huggingface.co/owner/name/tree/refs%2Fpr%2F1/folder/")
        #expect(change.revision == "refs/pr/1" && change.path == "folder")
    }

    @Test(arguments: [
        "http://huggingface.co/owner/name", "https://example.com/owner/name", "https://huggingface.co.example.com/a/b",
        "https://huggingface.co@example.com/a/b", "https://user:word@huggingface.co/a/b", "ftp://huggingface.co/a/b",
        "https://huggingface.co:8080/a/b", "file:///etc/passwd",
    ])
    func refusesOtherPlaces(_ text: String) {
        #expect(throws: ModelAddress.Refusal.notHuggingFace) { try ModelAddress(text) }
    }

    @Test(arguments: [
        "", "name", "a/b/c", "../b", "a/..", "a/.hidden", "own er/name", "https://huggingface.co/owner",
        "https://huggingface.co/datasets/owner/name", "https://huggingface.co/a%2Fb/c",
        "https://huggingface.co/a/b/blob/main/%2E%2E/c", "https://huggingface.co/a/b/blob/main/c%2F..%2Fd",
        "https://huggingface.co/a/b/tree/..%2F..",
    ])
    func refusesWhatIsNoModel(_ text: String) {
        #expect(throws: ModelAddress.Refusal.notAnAddress) { try ModelAddress(text) }
    }
}

@Suite struct HuggingFaceTests {
    private let commit = String(repeating: "a", count: 40)
    private let sha = String(repeating: "b", count: 64)

    private func answer(gated: String = "false", card: String = #"{"license":"mit"}"#) -> Data {
        func file(_ path: String) -> String {
            #"{"rfilename":"\#(path)","size":5,"blobId":"\#(commit)","lfs":{"sha256":"\#(sha)"}}"#
        }
        let files =
            ["model.gguf", "a/b.bin", "../out", "/etc/x", "a//b", "a/../b", #"c\\d"#, "Same", "same"].map(file)
            + [
                #"{"rfilename":"small.json","size":2,"blobId":"\#(commit)"}"#,
                #"{"rfilename":"without a checksum","size":2}"#,
                #"{"rfilename":"wrong","size":2,"lfs":{"sha256":"../../x"}}"#,
            ]
        return Data(
            #"{"id":"owner/name","sha":"\#(commit)","gated":\#(gated),"cardData":\#(card),"siblings":[\#(files.joined(separator: ","))]}"#
                .utf8)
    }

    private func look(_ transport: OneAnswer) async throws -> RemoteRepository {
        try await HuggingFace(transport: transport).repository(at: ModelAddress("owner/name"))
    }

    @Test func listsOnlyWhatCanBeCheckedAndStaysInItsFolder() async throws {
        let found = try await look(OneAnswer(data: answer()))
        #expect(found.commit == commit && found.license == "mit")
        #expect(found.files.map(\.path) == ["model.gguf", "a/b.bin", "small.json"])
        #expect(found.files.map(\.checksum) == [.sha256(sha), .sha256(sha), .gitBlob(commit)])
    }

    /// A file has gigabytes, and nobody has agreed to download it yet.
    @Test func endsTheTransferWhenItHasSeenEnough() async throws {
        let isCancelled = Mutex(false)
        let transport = OneAnswer(data: Data("hello".utf8)) { isCancelled.withLock { $0 = true } }
        let file = ModelFile(path: "f", size: 5, sha256: sha)
        let remote = RemoteRepository(repository: "owner/name", commit: commit, license: nil, files: [file])
        let data = try await HuggingFace(transport: transport).beginning(of: file, in: remote, bytes: 3)
        #expect(data == Data("hel".utf8) && isCancelled.withLock { $0 })
    }

    @Test func aLicenseMayBeMissingOrOneOfSeveral() async throws {
        #expect(try await look(OneAnswer(data: answer(card: "null"))).license == nil)
        #expect(try await look(OneAnswer(data: answer(card: "{}"))).license == nil)
        #expect(try await look(OneAnswer(data: answer(card: #"{"license":["a","b"]}"#))).license == "a, b")
    }

    @Test func saysWhyItCannotBeUsed() async {
        for gated in [#""auto""#, #""manual""#, "true"] {
            await #expect(throws: HuggingFace.Refusal.needsSignIn) {
                try await look(OneAnswer(data: answer(gated: gated)))
            }
        }
        for status in [401, 403, 404] {
            await #expect(throws: HuggingFace.Refusal.notFound) { try await look(OneAnswer(status: status)) }
        }
        for broken in [OneAnswer(status: 500), OneAnswer(data: Data("<html>".utf8))] {
            await #expect(throws: Problem.unavailable(service: "Hugging Face")) { try await look(broken) }
        }
    }

    @Test func redirectsOnlyLeadToTheServersOfTheSameService() {
        let page = URL(string: "https://huggingface.co/a")
        for (target, isRight) in [
            ("https://cdn-lfs.hf.co/x", true), ("https://us.aws.cdn.hf.co/x", true), ("https://huggingface.co/x", true),
            ("http://huggingface.co/x", false), ("https://example.com/x", false), ("https://nothf.co/x", false),
            ("https://github.com/x", false),
        ] { #expect(HTTPModelTransport.mayRedirect(from: page, to: URL(string: target)) == isRight, "\(target)") }
        let release = URL(string: "https://github.com/a")
        #expect(
            HTTPModelTransport.mayRedirect(
                from: release, to: URL(string: "https://release-assets.githubusercontent.com/x")))
    }
}

@Suite struct AddedModelsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "added-\(UUID().uuidString)")
    private let commit = String(repeating: "a", count: 40)

    private func model(_ repository: String = "owner/name", variant: String = "a", path: String = "f") -> AddedModel {
        AddedModel(
            from: RemoteRepository(repository: repository, commit: commit, license: nil, files: []), variant: variant,
            name: "Name", format: "format", files: [ModelFile(path: path, size: 1, checksum: .gitBlob(commit))])
    }

    @Test func areKept() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = AddedModels(folder: folder, name: "speech")
        #expect(list.load().isEmpty)
        try list.save([model(), model(variant: "b")])
        #expect(list.load() == [model(), model(variant: "b")])
        try Data("{".utf8).write(to: folder.appending(path: "speech.json"))
        #expect(list.load().isEmpty)
    }

    @Test func aChangedListCannotLeadOutOfTheFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = AddedModels(folder: folder, name: "speech")
        try list.save([
            model("../name"), model(path: "../f"), model(path: "/f"), model(path: "..\u{2F}\u{301}f"), model(),
        ])
        #expect(list.load() == [model()])
    }

    @Test func aDamagedEntryDoesNotTakeTheOthersWithIt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = AddedModels(folder: folder, name: "speech")
        try list.save([model(), model(variant: "b")])
        let file = folder.appending(path: "speech.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        // Without its format, and with a size nothing can have.
        let broken = text.replacing("\"format\"", with: "\"other\"", maxReplacements: 1)
        try Data(broken.utf8).write(to: file)
        #expect(list.load() == [model(variant: "b")])
        try Data(text.replacing(": 1", with: ": \(Int.max)", maxReplacements: 1).utf8).write(to: file)
        #expect(list.load() == [model(variant: "b")])
    }

    @Test func eachHasAFolderOfItsOwn() {
        let folders = [model(), model(variant: "b"), model("owner--name/x"), model("owner/name--x")].map(
            \.package.folder)
        #expect(Set(folders).count == 4)
        #expect(folders.allSatisfy { $0.hasPrefix("Added/") && $0.split(separator: "/").count == 2 })
    }

    /// As `git hash-object` says it.
    @Test func smallFilesAreCheckedToo() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = ModelFile(
            path: "small.json", size: 5, checksum: .gitBlob("b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0"))
        let package = ModelPackage(repository: "owner/name", revision: commit, files: [file], folder: "Added/x")
        let wrong = ModelStore(folder: folder, service: "models", transport: OneAnswer(data: Data("jello".utf8)))
        await #expect(throws: Problem.unavailable(service: "models")) { try await wrong.fetch([package]) { _ in } }
        let store = ModelStore(folder: folder, service: "models", transport: OneAnswer(data: Data("hello".utf8)))
        try await store.fetch([package]) { _ in }
        let place = store.location(of: package).appending(path: "small.json")
        try Data("jello".utf8).write(to: place)
        await #expect(throws: Problem.unavailable(service: "models")) { try await store.sealed(package) }
        try await store.fetch([package]) { _ in }
        let sealed = try await store.sealed(package)
        #expect(
            sealed[0].checksum
                == .sha256("2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"))
        #expect((store.freeSpace ?? 0) > 0)
    }
}
