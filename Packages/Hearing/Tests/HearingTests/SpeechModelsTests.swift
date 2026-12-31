import Core
import Foundation
import Hearing
import Synchronization
import Testing

@testable import Downloads
@testable import HearingLive

/// Models that answer with their own name, and files that arrive when the test says so.
private final class Shelf: ModelTransport {
    struct State {
        var broken: Set<String> = []
        /// Do not start the next time.
        var brokenOnce: Set<String> = []
        /// Starting does not end.
        var isSlow = false
        /// The same for these alone.
        var stuck: Set<String> = []
        var starts: [String] = []
        var stopped: [String] = []
        var isOffline = false
        var isOpen = true
    }

    let folder = URL.temporaryDirectory.appending(path: "speech-models-\(UUID().uuidString)")
    let state = Mutex(State())

    struct Named: SpeechRecognizer {
        let name: String
        let shelf: Shelf

        func text(of audio: [Float], speech: UUID) async throws -> String {
            if shelf.state.withLock({ $0.broken.contains(name) }) { throw TimedOut() }
            return name
        }

        func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
            Recognition(text: try await text(of: audio, speech: UUID()), confidence: 1)
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func engine(_ name: String) -> SpeechEngine {
        // The SHA-256 of "hello".
        let file = ModelFile(
            path: "weights", size: 5, sha256: "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        return SpeechEngine(
            model: SpeechModel(id: name, name: name, size: 5, languages: 2),
            package: ModelPackage(repository: "test/\(name)", revision: "1", files: [file])
        ) { [self] _, _ in
            state.withLock { $0.starts.append(name) }
            while state.withLock({ $0.isSlow || $0.stuck.contains(name) }) {
                try await Task.sleep(for: .milliseconds(1))
            }
            if state.withLock({ $0.broken.contains(name) || $0.brokenOnce.remove(name) != nil }) { throw TimedOut() }
            return RunningRecognizer(recognizer: Named(name: name, shelf: self), usesClips: name == "standard") {
                self.state.withLock { $0.stopped.append(name) }
            }
        }
    }

    func models(chosen: String? = nil, here: [String], patience: Duration = .seconds(60)) throws -> LiveSpeechModels {
        for name in here {
            let place = folder.appending(path: "test--\(name)")
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data("hello".utf8).write(to: place.appending(path: "weights"))
        }
        return LiveSpeechModels(
            chosen: chosen, folder: folder, engines: ["standard", "other", "third"].map(engine),
            store: ModelStore(folder: folder, service: "test", transport: self), patience: patience)
    }

    func open(_ url: URL, from offset: Int) async throws -> ModelResponse {
        if state.withLock({ $0.isOffline }) { throw Problem.offline }
        while !state.withLock({ $0.isOpen }) { try await Task.sleep(for: .milliseconds(1)) }
        let (chunks, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        continuation.yield(Data("hello".utf8.dropFirst(offset)))
        continuation.finish()
        return ModelResponse(continuesAtOffset: true, chunks: chunks)
    }
}

@Suite struct SpeechModelsTests {
    private let shelf = Shelf()

    private func now(_ models: LiveSpeechModels) async -> SpeechModelsSnapshot {
        var all = await models.snapshots().makeAsyncIterator()
        return await all.next()!
    }

    /// Chooses it and waits until it understands speech.
    private func change(_ models: LiveSpeechModels, to id: String) async throws {
        await models.use(id)
        try await until { await self.now(models).inUse == id }
    }

    private func heard(_ recognizer: SwitchingRecognizer) async throws -> String {
        try await recognizer.text(of: [], speech: UUID())
    }

    @Test func withoutAChoiceTheStandardIsUsed() async throws {
        for chosen in [nil, "from a newer version"] {
            let models = try shelf.models(chosen: chosen, here: ["standard", "other"])
            #expect(try await heard(models.loaded()) == "standard")
            let snapshot = await now(models)
            #expect(snapshot.chosen == "standard" && snapshot.inUse == "standard")
            #expect(snapshot.entries.map(\.state) == [.ready, .ready, .absent])
        }
    }

    @Test func nothingIsLoadedBeforeSomethingListens() async throws {
        let models = try shelf.models(here: ["standard", "other"])
        await models.use("other")
        #expect(shelf.state.withLock { $0.starts.isEmpty })
        #expect(try await heard(models.loaded()) == "other")
        #expect(shelf.state.withLock { $0.starts } == ["other"])
    }

    /// The Neural Engine can prepare a new model for many minutes.
    @Test func theNextChoiceDoesNotWaitForAModelThatLoadsForEver() async throws {
        let models = try shelf.models(here: ["standard", "other", "third"])
        let recognizer = try await models.loaded()
        shelf.state.withLock { $0.stuck = ["other"] }
        await models.use("other")
        try await until { self.shelf.state.withLock { $0.starts.contains("other") } }
        try await change(models, to: "third")
        #expect(try await heard(recognizer) == "third")
        #expect(await now(models)["other"]?.state == .ready)
        // Nobody needs it any more when it is there at last.
        shelf.state.withLock { $0.stuck = [] }
        try await until { self.shelf.state.withLock { $0.stopped.contains("other") } }
        #expect(await now(models).inUse == "third")
    }

    @Test func aModelThatLoadsForEverIsGivenUp() async throws {
        let models = try shelf.models(here: ["standard", "other"], patience: .milliseconds(20))
        let recognizer = try await models.loaded()
        shelf.state.withLock { $0.stuck = ["other"] }
        defer { shelf.state.withLock { $0.stuck = [] } }
        await models.use("other")
        try await until { await self.now(models)["other"]?.state == .broken }
        #expect(try await heard(recognizer) == "standard")
    }

    @Test func switchesWithoutANewStart() async throws {
        let models = try shelf.models(here: ["standard", "other"])
        let recognizer = try await models.loaded()
        #expect(recognizer.current?.running.usesClips == true)
        try await change(models, to: "other")
        #expect(try await heard(recognizer) == "other")
        #expect(recognizer.current?.running.usesClips == false)
        try await until { self.shelf.state.withLock { $0.stopped } == ["standard"] }
    }

    @Test func theOldOneGoesOnUntilTheNewOneIsDownloaded() async throws {
        shelf.state.withLock { $0.isOpen = false }
        let models = try shelf.models(here: ["standard"])
        let recognizer = try await models.loaded()
        await models.use("other")
        #expect(await now(models)["other"]?.state == .downloading(0))
        #expect(await now(models).chosen == "other")
        #expect(try await heard(recognizer) == "standard")
        shelf.state.withLock { $0.isOpen = true }
        try await until { await self.now(models).inUse == "other" }
        #expect(try await heard(recognizer) == "other")
    }

    /// The app was closed during the download.
    @Test func aChosenModelThatIsMissingIsFetchedAfterTheStart() async throws {
        let models = try shelf.models(chosen: "other", here: ["standard"])
        _ = try await models.loaded()
        try await until { await self.now(models).inUse == "other" }
    }

    @Test func withoutAConnectionTheOldOneStaysAndASecondTryWorks() async throws {
        shelf.state.withLock { $0.isOffline = true }
        let models = try shelf.models(here: ["standard"])
        let recognizer = try await models.loaded()
        await models.use("other")
        try await until { await self.now(models)["other"]?.state == .failed(.offline) }
        #expect(try await heard(recognizer) == "standard")
        shelf.state.withLock { $0.isOffline = false }
        await models.use("other")
        try await until { await self.now(models).inUse == "other" }
    }

    @Test func theStandardIsFetchedToFallBackOn() async throws {
        let models = try shelf.models(chosen: "other", here: ["other"])
        #expect(try await heard(models.loaded()) == "other")
        try await until { await self.now(models)["standard"]?.state == .ready }
        #expect(await now(models).inUse == "other")
        #expect(shelf.state.withLock { $0.starts } == ["other"])
    }

    @Test func damagedFilesAreDownloadedAgain() async throws {
        let models = try shelf.models(chosen: "other", here: ["standard", "other"])
        // The size is right, the content is not.
        let weights = shelf.folder.appending(path: "test--other/weights")
        try Data("jello".utf8).write(to: weights)
        shelf.state.withLock {
            $0.brokenOnce = ["other"]
            $0.isOpen = false
        }
        #expect(try await heard(models.loaded()) == "standard")
        shelf.state.withLock { $0.isOpen = true }
        try await until { await self.now(models).inUse == "other" }
        #expect(try Data(contentsOf: weights) == Data("hello".utf8))
    }

    @Test func chosenAgainWhileItsDownloadEndsItIsDownloadedAnyway() async throws {
        shelf.state.withLock { $0.isOpen = false }
        let models = try shelf.models(here: ["standard"])
        _ = try await models.loaded()
        await models.use("other")
        async let deleted: Void = models.delete("other")
        try await until { await self.now(models).chosen == "standard" }
        await models.use("other")
        await deleted
        shelf.state.withLock { $0.isOpen = true }
        try await until { await self.now(models).inUse == "other" }
    }

    @Test func aChoiceDoesNotWaitForTheOneBefore() async throws {
        let models = try shelf.models(here: ["standard", "other", "third"])
        _ = try await models.loaded()
        shelf.state.withLock { $0.isSlow = true }
        await models.use("other")
        await models.use("third")
        let snapshot = await now(models)
        #expect(snapshot.chosen == "third" && snapshot.inUse == "standard")
        shelf.state.withLock { $0.isSlow = false }
        try await until { await self.now(models).inUse == "third" }
    }

    @Test func oneThatDoesNotStartIsReplacedByTheStandard() async throws {
        shelf.state.withLock { $0.broken = ["other"] }
        let models = try shelf.models(chosen: "other", here: ["standard", "other"])
        let recognizer = try await models.loaded()
        #expect(try await heard(recognizer) == "standard")
        let snapshot = await now(models)
        #expect(snapshot.inUse == "standard" && snapshot.chosen == "other" && snapshot["other"]?.state == .broken)
        // Chosen once more it gets another chance.
        shelf.state.withLock { $0.broken = [] }
        try await change(models, to: "other")
        #expect(try await heard(recognizer) == "other")
    }

    @Test func whatWasSaidIsNotLostWhenOneGivesUp() async throws {
        let models = try shelf.models(chosen: "other", here: ["standard", "other"])
        let recognizer = try await models.loaded()
        #expect(try await heard(recognizer) == "other")
        shelf.state.withLock { $0.broken = ["other"] }
        async let first = heard(recognizer)
        async let second = heard(recognizer)
        #expect(try await [first, second] == ["standard", "standard"])
        #expect(await now(models)["other"]?.state == .broken)
        #expect(shelf.state.withLock { $0.stopped } == ["other"])
        #expect(shelf.state.withLock { $0.starts } == ["other", "standard"])
    }

    @Test func aFailureOfTheStandardIsTold() async throws {
        let models = try shelf.models(here: ["standard"])
        let recognizer = try await models.loaded()
        shelf.state.withLock { $0.broken = ["standard"] }
        await #expect(throws: TimedOut.self) { try await heard(recognizer) }
        let never = try shelf.models(here: ["standard"])
        await #expect(throws: Problem.unavailable(service: ModelPart.service)) { try await never.loaded() }
    }

    @Test func onlyWhatNobodyUsesIsDeleted() async throws {
        let models = try shelf.models(here: ["standard", "other", "third"])
        _ = try await models.loaded()
        try await change(models, to: "other")
        for name in ["standard", "other", "third"] { await models.delete(name) }
        let snapshot = await now(models)
        #expect(snapshot.entries.map(\.state) == [.ready, .ready, .absent])
        #expect(!snapshot.canDelete("standard") && !snapshot.canDelete("other"))
    }

    @Test func deletingEndsADownload() async throws {
        shelf.state.withLock { $0.isOpen = false }
        let models = try shelf.models(here: ["standard"])
        _ = try await models.loaded()
        await models.use("other")
        await models.delete("other")
        let snapshot = await now(models)
        #expect(snapshot["other"]?.state == .absent && snapshot.chosen == "standard")
    }

    @Test func stoppingEndsTheProgram() async throws {
        let models = try shelf.models(chosen: "other", here: ["standard", "other"])
        _ = try await models.loaded()
        await models.stop()
        #expect(shelf.state.withLock { $0.stopped } == ["other"])
    }

    @Test func clipsAreOnlyForThoseThatNeedThem() async throws {
        let models = try shelf.models(here: ["standard", "other"])
        let clips = ClipsWhereNeeded(clips: FakeClips(), recognizer: try await models.loaded())
        #expect(await clips.ready().count == 2)
        try await change(models, to: "other")
        #expect(await clips.ready().isEmpty)
    }

    @Test func everyRealModelIsComplete() {
        #expect(Set(SpeechEngine.all.map(\.id)).count == SpeechEngine.all.count)
        #expect(SpeechEngine.all[0].id == SpeechEngine.standard.id)
        for engine in SpeechEngine.all {
            #expect(engine.package.revision.count == 40)
            #expect(engine.package.files.allSatisfy { $0.checksum.isPlausible && $0.size > 0 })
            #expect(!String(localized: engine.model.note).hasPrefix("speechModel."))
        }
    }
}
