import Core
import Downloads
import Foundation
import LocalModel
import LocalRuntime
import LocalRuntimeStub
import Synchronization
import Testing

@testable import LocalModelLive

@Suite struct LiveLocalModelTests {
    private let list = ["button Reply"]

    /// Patient, so that a busy Mac changes nothing.
    private func rules(_ change: (inout LiveLocalModel.Rules) -> Void = { _ in }) -> LiveLocalModel.Rules {
        var rules = LiveLocalModel.Rules()
        rules.answerLimit = .seconds(30)
        rules.memory = 0
        change(&rules)
        return rules
    }

    private func model(
        _ stub: StubServer, _ rules: LiveLocalModel.Rules, starts: @escaping @Sendable () -> Void = {}
    ) throws -> LiveLocalModel {
        LiveLocalModel(files: try completeFiles(), rules: rules) { _ in
            starts()
            return try stub.process()
        }
    }

    @Test func answersOnlyWhenItIsSwitchedOnAndLoaded() async throws {
        let stub = try await StubServer { _ in StubServer.answer("click 001", logprob: -0.05) }
        let model = try model(stub, rules())
        await model.read(list)
        #expect(await model.answer("click reply", on: list) == nil)
        #expect(await !model.isLoaded)

        await model.setOn(true)
        #expect(await !model.isLoaded, "Switching on takes no memory yet")
        await model.read(list)
        let answer = await model.answer("click reply", on: list)
        #expect(answer?.text == "click 001")
        #expect(abs((answer?.probability ?? 0) - exp(-0.05)) < 0.001)

        await model.setOn(false)
        #expect(await !model.isLoaded)
        #expect(await model.answer("click reply", on: list) == nil)
    }

    @Test func readsAListOnlyOnce() async throws {
        let stub = try await StubServer()
        let model = try model(stub, rules())
        await model.setOn(true)
        await model.read(list)
        await model.read(list)
        #expect(stub.questions.count == 1)
        #expect(stub.questions[0].body.contains(#""n_predict":0"#))
        await model.read(["button Archive"])
        #expect(stub.questions.count == 2)
        await model.stop()
    }

    @Test func isNotWaitedForWhenItIsSlow() async throws {
        let stub = try await StubServer { $0.body.contains(#""n_predict":0"#) ? StubServer.answer("") : nil }
        let model = try model(stub, rules { $0.answerLimit = .milliseconds(50) })
        await model.setOn(true)
        await model.read(list)
        #expect(await model.answer("click reply", on: list) == nil)
        await model.stop()
    }

    @Test func leavesTheMemoryAfterAWhileOfQuiet() async throws {
        let starts = Mutex(0)
        let model = try model(try await StubServer(), rules { $0.quiet = .milliseconds(20) }) {
            starts.withLock { $0 += 1 }
        }
        await model.setOn(true)
        await model.read(list)
        try await eventually { await !model.isLoaded }
        // Nobody meant Gallium, so talk alone does not load it again.
        await model.read(list)
        #expect(starts.withLock { $0 } == 1)
        await model.wasNeeded()
        #expect(starts.withLock { $0 } == 2)
        try await eventually { await !model.isLoaded }
        await model.read(list)
        #expect(starts.withLock { $0 } == 3)
        await model.stop()
    }

    @Test func restsAfterACrash() async throws {
        let starts = Mutex(0)
        let stub = try await StubServer()
        let crashing = Mutex<LocalServer?>(nil)
        let model = LiveLocalModel(files: try completeFiles(), rules: rules()) { _ in
            starts.withLock { $0 += 1 }
            let server = try stub.process()
            crashing.withLock { $0 = server }
            return server
        }
        await model.setOn(true)
        await model.read(list)
        let server = crashing.withLock { $0 }
        server?.stop()
        await server?.waitUntilGone()
        await model.read(["button Archive"])
        #expect(await !model.isLoaded)
        #expect(starts.withLock { $0 } == 1)
    }

    @Test func aHalfDownloadIsDeletedWhenItIsSwitchedOff() async throws {
        let files = LocalModelFiles(
            folder: .temporaryDirectory.appending(path: "local-model-\(UUID().uuidString)"))
        let part = files.weights
        try FileManager.default.createDirectory(
            at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("part".utf8).write(to: part)
        let model = LiveLocalModel(files: files, rules: rules())
        await model.stop()
        #expect(FileManager.default.fileExists(atPath: part.path))
        await model.setOn(false)
        #expect(!FileManager.default.fileExists(atPath: part.path))
    }

    @Test func leavesAtOnceWhenMemoryIsCriticalAndStaysAway() async throws {
        let starts = Mutex(0)
        let model = try model(try await StubServer(), rules()) { starts.withLock { $0 += 1 } }
        await model.setOn(true)
        await model.read(list)
        #expect(await model.isLoaded)
        await model.memoryIs(.critical)
        #expect(await !model.isLoaded)
        await model.read(list)
        #expect(await !model.isLoaded)
        #expect(starts.withLock { $0 } == 1)
    }

    @Test func doesNotStayUnusedWhileMemoryIsShort() async throws {
        let model = try model(try await StubServer(), rules { $0.quietWhenShort = .milliseconds(20) })
        await model.setOn(true)
        await model.read(list)
        await model.memoryIs(.normal)
        #expect(await model.isLoaded)
        await model.memoryIs(.short)
        try await eventually { await !model.isLoaded }
        // It is no reason to do without it.
        await model.memoryIs(.normal)
        await model.wasNeeded()
        #expect(await model.answer("click reply", on: list) != nil)
        await model.stop()
    }

    @Test func aFailingProgramIsNotStartedAgainAndAgain() async throws {
        let starts = Mutex(0)
        let model = LiveLocalModel(files: try completeFiles(), rules: rules()) { _ in
            starts.withLock { $0 += 1 }
            throw Problem.stuck
        }
        await model.setOn(true)
        await model.read(list)
        await model.read(list)
        #expect(starts.withLock { $0 } == 1)
    }

    @Test func deletingTakesTheFilesAndTheSwitch() async throws {
        let files = try completeFiles()
        let stub = try await StubServer()
        let model = LiveLocalModel(files: files, rules: rules()) { _ in try stub.process() }
        await model.setOn(true)
        await model.read(list)
        await model.remove()
        #expect(!files.isComplete)
        #expect(await !model.isLoaded)
        var states = await model.states().makeAsyncIterator()
        #expect(await states.next() == .absent)
    }

    @Test func aFullDiskHasOneName() {
        #expect(LocalModelState.diskFull == .unexpected(detail: ModelStore.diskFull))
    }

    @Test func aChangedProgramIsNeverStarted() async throws {
        // The size is right, the content is not.
        let files = try completeFiles()
        await #expect(throws: Problem.unavailable(service: "local model")) { try await files.program() }
        #expect(!files.isComplete)
        let others = try completeFiles()
        await #expect(throws: Problem.unavailable(service: "local model")) { try await others.checkWeights() }
        #expect(!others.isComplete)
    }

    @Test func everythingDownloadedHasItsLicense() {
        for notice in LocalModelNotice.all { #expect(notice.text.count > 1_000) }
        #expect(LocalModelNotice.all[0].text.contains("MIT License"))
        #expect(LocalModelNotice.all[1].text.contains("LFM"))
    }
}
