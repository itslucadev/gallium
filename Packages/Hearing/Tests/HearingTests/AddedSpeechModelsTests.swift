import Core
import Foundation
import Hearing
import Synchronization
import Testing

@testable import Downloads
@testable import HearingLive

/// A Hugging Face with one repository. Every file holds "hello".
private final class Hub: ModelTransport {
    static let commit = String(repeating: "a", count: 40)
    static let hello = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"

    let folder = URL.temporaryDirectory.appending(path: "added-speech-\(UUID().uuidString)")
    let paths = Mutex(["one.words", "two.words"])
    let isGated = Mutex(false)
    let isOffline = Mutex(false)
    let beginnings = Mutex<[String: Data]>([:])
    /// What the added model writes for silence and for a sentence. Nil: it fails.
    let answers = Mutex<(silence: String?, sentence: String?)>(("", "Hello."))
    let trials = Mutex(0)
    /// The added model does not answer.
    let isStuck = Mutex(false)

    deinit { try? FileManager.default.removeItem(at: folder) }

    func open(_ url: URL, from offset: Int) async throws -> ModelResponse {
        if isOffline.withLock({ $0 }) { throw Problem.offline }
        guard url.path().contains("somebody/model") else { throw HTTPStatus(code: 401) }
        let (chunks, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        if url.path().hasPrefix("/api/") {
            let files = paths.withLock { $0 }.map {
                #"{"rfilename":"\#($0)","size":5,"lfs":{"sha256":"\#(Self.hello)"}}"#
            }
            let gated = isGated.withLock { $0 } ? #""auto""# : "false"
            continuation.yield(
                Data(
                    #"{"id":"somebody/model","sha":"\#(Self.commit)","gated":\#(gated),"cardData":{"license":"mit"},"siblings":[\#(files.joined(separator: ","))]}"#
                        .utf8))
        } else {
            #expect(url.path().contains("/resolve/\(Self.commit)/"))
            let data = beginnings.withLock { $0[url.lastPathComponent] } ?? Data("hello".utf8)
            continuation.yield(data.dropFirst(offset))
        }
        continuation.finish()
        return ModelResponse(continuesAtOffset: true, chunks: chunks)
    }

    private struct Recognizer: SpeechRecognizer {
        let hub: Hub

        func text(of audio: [Float], speech: UUID) async throws -> String {
            let answers = hub.answers.withLock { $0 }
            let isSilence = audio.allSatisfy { $0 == 0 }
            if isSilence { hub.trials.withLock { $0 += 1 } }
            while hub.isStuck.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
            guard let text = isSilence ? answers.silence : answers.sentence else { throw TimedOut() }
            return text
        }

        func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
            Recognition(text: try await text(of: audio, speech: UUID()), confidence: 1)
        }
    }

    private struct Standard: SpeechRecognizer {
        func text(of audio: [Float], speech: UUID) async throws -> String { "standard" }
        func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
            Recognition(text: "standard", confidence: 1)
        }
    }

    private struct Clips: LanguageClips {
        func ready() async -> [[Float]] { [[0.1, 0.2]] }
    }

    func models(chosen: String? = nil, real: Bool = false) throws -> LiveSpeechModels {
        let file = ModelFile(path: "weights", size: 5, sha256: Self.hello)
        let place = folder.appending(path: "test--standard")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: place.appending(path: "weights"))
        let standard = SpeechEngine(
            model: SpeechModel(id: "standard", name: "standard", size: 5, languages: 2),
            package: ModelPackage(repository: "test/standard", revision: "1", files: [file])
        ) { _, _ in RunningRecognizer(recognizer: Standard()) }
        let words = SpeechFormat(
            id: "words", name: "Words",
            variants: { repository, _ in
                repository.files.filter { $0.path.hasSuffix(".words") }.map {
                    .init(path: $0.path, name: $0.path, files: [$0])
                }
            }, start: { [self] _, _, _ in RunningRecognizer(recognizer: Recognizer(hub: self)) })
        return LiveSpeechModels(
            chosen: chosen, folder: folder, engines: [standard],
            store: ModelStore(folder: folder, service: "test", transport: self), server: HuggingFace(transport: self),
            formats: real ? SpeechFormat.all : [words], trial: SpeechTrial(clips: { Clips() }, said: ["hello"]))
    }
}

@Suite struct AddedSpeechModelsTests {
    private let hub = Hub()

    private func now(_ models: LiveSpeechModels) async -> SpeechModelsSnapshot {
        var all = await models.snapshots().makeAsyncIterator()
        return await all.next()!
    }

    private func added(_ models: LiveSpeechModels, _ index: Int = 0) async throws -> String {
        let offer = try await models.look(at: "somebody/model")
        return try await models.add(offer.variants[index], of: offer)
    }

    @Test func showsWhatIsThereBeforeAnythingIsLoaded() async throws {
        let models = try hub.models()
        let offer = try await models.look(at: "https://huggingface.co/somebody/model")
        #expect(offer.repository == "somebody/model" && offer.commit == Hub.commit && offer.license == "mit")
        #expect(offer.variants.map(\.name) == ["one.words", "two.words"] && offer.variants.map(\.size) == [5, 5])
        #expect(offer.freeSpace != nil && offer.fits(offer.variants[0]))
        let file = try await models.look(at: "https://huggingface.co/somebody/model/blob/main/two.words")
        #expect(file.variants.map(\.name) == ["two.words"])
        #expect(await now(models).entries.count == 1)
    }

    @Test func isDownloadedTriedAndUsed() async throws {
        let models = try hub.models()
        let recognizer = try await models.loaded()
        let id = try await added(models)
        #expect(await now(models)[id]?.state == .absent)
        #expect(await now(models)[id]?.model.origin == .init(repository: "somebody/model", license: "mit"))
        await models.use(id)
        try await until { await self.now(models).inUse == id }
        #expect(try await recognizer.text(of: [1], speech: UUID()) == "Hello.")
        #expect(hub.trials.withLock { $0 } == 1)

        // Still there after a new start, and not tried again.
        let later = try hub.models(chosen: id)
        #expect(try await later.loaded().text(of: [1], speech: UUID()) == "Hello.")
        #expect(hub.trials.withLock { $0 } == 1)
    }

    private static let unusable: [[String?]] = [
        [nil, "Hello."], ["", nil], ["", ""], ["", "I am doing well."],
        [String(repeating: "la ", count: 40), "Hello."],
    ]

    @Test(arguments: unusable) func onesThatDoNotWorkLeaveTheOldOneInUse(_ answers: [String?]) async throws {
        hub.answers.withLock { $0 = (answers[0], answers[1]) }
        let models = try hub.models()
        let recognizer = try await models.loaded()
        let id = try await added(models)
        await models.use(id)
        try await until { await self.now(models)[id]?.state == .broken }
        #expect(await now(models).inUse == "standard")
        #expect(try await recognizer.text(of: [1], speech: UUID()) == "standard")
    }

    @Test func nobodyWaitsForTheTrialOfAModelThatIsDeleted() async throws {
        hub.isStuck.withLock { $0 = true }
        defer { hub.isStuck.withLock { $0 = false } }
        let models = try hub.models()
        _ = try await models.loaded()
        let id = try await added(models)
        await models.use(id)
        try await until { self.hub.trials.withLock { $0 } == 1 }
        let start = ContinuousClock.now
        await models.delete(id)
        // The trial itself would wait for 20 s.
        #expect(ContinuousClock.now - start < .seconds(10))
        #expect(await now(models).entries.map(\.id) == ["standard"])
        #expect(await now(models).inUse == "standard")
    }

    @Test func leavesTheListWhenItIsDeleted() async throws {
        let models = try hub.models()
        _ = try await models.loaded()
        let (one, two) = (try await added(models), try await added(models, 1))
        #expect(await now(models).entries.map(\.id) == ["standard", one, two])
        await models.use(one)
        try await until { await self.now(models).inUse == one }
        await models.delete(one)
        #expect(await now(models)[one]?.state == .ready)
        await models.delete(two)
        #expect(await now(models)[two] == nil)
        await models.use(nil)
        try await until { await self.now(models).inUse == "standard" }
        await models.delete(one)
        #expect(await now(models).entries.map(\.id) == ["standard"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: hub.folder.appending(path: "Added").path).isEmpty)
        let later = try hub.models()
        #expect(await now(later).entries.count == 1)
    }

    @Test func addingTwiceIsNoSecondOne() async throws {
        let models = try hub.models()
        let ids = [try await added(models), try await added(models)]
        #expect(Set(ids).count == 1)
        #expect(await now(models).entries.count == 2)
    }

    @Test func onlyWhatWasOfferedCanBeAdded() async throws {
        let models = try hub.models()
        let offer = try await models.look(at: "somebody/model")
        await #expect(throws: SpeechModelRefusal.self) {
            try await models.add(.init(id: "other", name: "", size: 1), of: offer)
        }
        let old = FakeSpeechModels.offer
        await #expect(throws: SpeechModelRefusal.self) { try await models.add(old.variants[0], of: old) }
    }

    @Test func saysWhyNothingWorks() async throws {
        let models = try hub.models(real: true)
        func refusal(_ address: String = "somebody/model") async -> SpeechModelRefusal? {
            do { _ = try await models.look(at: address) } catch { return error as? SpeechModelRefusal }
            return nil
        }
        #expect(await refusal("hello") == .notAnAddress)
        #expect(await refusal("https://example.com/a/b") == .notHuggingFace)
        #expect(await refusal("nobody/nothing") == .notFound)
        let supported = SpeechFormat.all.map(\.name)
        for (path, name) in [
            ("model.safetensors", "Safetensors (Transformers, MLX)"), ("ggml-base.bin", "whisper.cpp (ggml)"),
            ("de.tzf.gz", "TinyASR (tzf)"), ("a.gguf", "GGUF"),
            ("a-00001-of-00002.gguf", "GGUF (00001-of-...)"), ("X.mlmodelc/model.mil", "Core ML"),
            ("README.md", nil),
        ] {
            hub.paths.withLock { $0 = [path] }
            #expect(await refusal() == .unsupported(found: name, supported: supported))
        }
        hub.isGated.withLock { $0 = true }
        #expect(await refusal() == .needsSignIn)
        hub.isOffline.withLock { $0 = true }
        #expect(await refusal() == .problem(.offline))
    }

    // MARK: The real formats

    private func offered(_ paths: [String]) async throws -> SpeechModelOffer {
        hub.paths.withLock { $0 = paths }
        return try await hub.models(real: true).look(at: "somebody/model")
    }

    private func parakeet(_ folder: String, _ joint: String) -> [String] {
        ["Preprocessor", "Encoder", "Decoder", joint].map { "\(folder)\($0).mlmodelc/model.mil" }
            + ["\(folder)parakeet_vocab.json"]
    }

    @Test func findsParakeetInTheRootAndInFolders() async throws {
        let root = try await offered(
            parakeet("", "JointDecisionv3") + ["Other.mlmodelc/model.mil", "run.py", "JointDecision.mlmodelc/x"])
        #expect(root.variants.map(\.name) == ["model"] && root.variants[0].size == 25)
        let folders = try await offered(parakeet("a/", "JointDecisionv3") + parakeet("b/", "JointDecision"))
        #expect(folders.variants.map(\.name) == ["a", "b"])
        let alike = try await offered(parakeet("x/a/", "JointDecisionv3") + parakeet("y/a/", "JointDecisionv3"))
        #expect(Set(alike.variants.map(\.id)).count == 2)
        await #expect(throws: SpeechModelRefusal.self) {
            try await offered(parakeet("", "JointDecisionv3").filter { !$0.hasPrefix("Decoder") })
        }
    }

    private func header(_ flag: String) -> Data {
        func number(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func text(_ text: String) -> Data { number(UInt64(text.utf8.count)) + Data(text.utf8) }
        return Data("GGUF".utf8) + number(UInt32(3)) + number(UInt64(0)) + number(UInt64(1))
            + text(flag) + number(UInt32(7)) + number(UInt8(1))
    }

    @Test func findsModelsForLlamaAndSuggestsAPrecision() async throws {
        let paths = [
            "A-0.6B-BF16.gguf", "A-0.6B-Q4_K_M.gguf", "A-0.6B-Q8_0.gguf", "A-0.6B-imatrix.gguf",
            "A-0.6B-F16-00001-of-00002.gguf", "mmproj-A-0.6B-BF16.gguf", "mmproj-A-0.6B-Q8_0.gguf",
        ]
        hub.beginnings.withLock { $0 = ["mmproj-A-0.6B-BF16.gguf": header("clip.has_audio_encoder")] }
        hub.beginnings.withLock { $0["mmproj-A-0.6B-Q8_0.gguf"] = header("clip.has_audio_encoder") }
        let offer = try await offered(paths)
        #expect(offer.variants.map(\.name) == ["A-0.6B-Q8_0", "A-0.6B-Q4_K_M", "A-0.6B-BF16"])

        // The same files of a model that sees and does not hear.
        hub.beginnings.withLock { $0 = $0.mapValues { _ in header("clip.has_vision_encoder") } }
        await #expect(
            throws: SpeechModelRefusal.unsupported(
                found: "GGUF", supported: SpeechFormat.all.map(\.name))
        ) {
            try await offered(paths)
        }
    }
}
