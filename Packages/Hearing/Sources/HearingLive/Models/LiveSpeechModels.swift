import Core
import Downloads
import Foundation
import Hearing
import LocalRuntime

/// Downloads the speech models, loads the chosen one and falls back to the standard if it fails. Speech is understood
/// all the time: the old one goes only when the new one is ready.
public actor LiveSpeechModels: SpeechModelControl {
    private struct InUse {
        let engine: SpeechEngine
        let number: Int
        let stop: @Sendable () async -> Void
    }

    private let folder: URL
    /// The first one is the standard.
    private let engines: [SpeechEngine]
    private let store: ModelStore
    private let snapshot: Broadcast<SpeechModelsSnapshot>
    /// What hearing gets, whichever model is in use.
    private let recognizer = SwitchingRecognizer()

    private var chosen: SpeechEngine
    private var inUse: InUse?
    /// Something listens, so one has to be in memory.
    private var isNeeded = false
    private var settling: Task<Void, any Error>?
    private var downloads: [String: Task<Void, Never>] = [:]
    private var progress: [String: Double] = [:]
    /// Downloads that did not work.
    private var failures: [String: Problem] = [:]
    /// Models that did not start or gave up.
    private var broken: Set<String> = []

    /// - Parameter chosen: What the user chose earlier. Nil or an unknown name is the standard.
    public init(
        chosen: String? = nil, folder: URL = .applicationSupportDirectory.appending(path: "Gallium/Models")
    ) {
        self.init(chosen: chosen, folder: folder, engines: SpeechEngine.all)
    }

    init(chosen id: String?, folder: URL, engines: [SpeechEngine], store: ModelStore? = nil) {
        let store = store ?? ModelStore(folder: folder, service: ModelPart.service)
        let chosen = engines.first { $0.id == id } ?? engines[0]
        self.folder = folder
        self.engines = engines
        self.store = store
        self.chosen = chosen
        snapshot = Broadcast(
            SpeechModelsSnapshot(
                entries: engines.map { .init($0.model, store.isComplete($0.package) ? .ready : .absent) },
                standard: engines[0].id, chosen: chosen.id))
        recognizer.whenOneFails { [weak self] number in await self?.replace(number) ?? false }
    }

    private var standard: SpeechEngine { engines[0] }

    // MARK: For hearing

    /// What has to be there before anything can be understood. The chosen one, if it is there already.
    var package: ModelPackage { target.package }

    /// Loads a model if none is loaded. The one behind it can change later.
    func loaded() async throws -> SwitchingRecognizer {
        isNeeded = true
        try await settle()
        fetchMissing()
        return recognizer
    }

    // MARK: SpeechModelControl

    public func snapshots() -> AsyncStream<SpeechModelsSnapshot> {
        publish()
        return snapshot.stream()
    }

    public func use(_ id: String?) async {
        chosen = engines.first { $0.id == id } ?? standard
        broken.remove(chosen.id)
        failures[chosen.id] = nil
        publish()
        fetchMissing()
        // Nobody waits for it: loading takes seconds, and the next choice may come before it is over.
        _ = settled()
    }

    public func delete(_ id: String) async {
        guard let engine = engines.first(where: { $0.id == id }), id != standard.id else { return }
        if chosen.id == id { chosen = inUse.map(\.engine).flatMap { $0.id == id ? nil : $0 } ?? standard }
        // It may just be loading.
        try? await settling?.value
        guard inUse?.engine.id != id else { return publish() }
        downloads[id]?.cancel()
        await downloads[id]?.value
        // Chosen again meanwhile.
        guard chosen.id != id else { return fetchMissing() }
        do {
            try await store.remove(engine.package)
            if engine.needsLlama { try await llama.removeIfUnused() }
            failures[id] = nil
        } catch {
            failures[id] = .unexpected(detail: "speech model not removed")
        }
        broken.remove(id)
        publish()
    }

    public func stop() async {
        isNeeded = false
        for download in downloads.values { download.cancel() }
        try? await settling?.value
        await inUse?.stop()
    }

    // MARK: Downloads

    private var llama: LlamaProgram { LlamaProgram(folder: folder, service: ModelPart.service) }

    private func isComplete(_ engine: SpeechEngine) -> Bool { store.isComplete(engine.package) }

    /// The chosen one, and the standard, which must be there when another one fails. When nothing listens yet, hearing
    /// will download the standard, together with everything else it needs.
    private func fetchMissing() {
        for engine in [chosen, standard] where !isComplete(engine) && (isNeeded || engine.id != standard.id) {
            startDownload(engine)
        }
    }

    private func startDownload(_ engine: SpeechEngine) {
        guard downloads[engine.id] == nil else { return }
        failures[engine.id] = nil
        progress[engine.id] = 0
        downloads[engine.id] = Task { await fetch(engine) }
        publish()
    }

    private func fetch(_ engine: SpeechEngine) async {
        let (values, sink) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let showing = Task {
            for await value in values where value >= (progress[engine.id] ?? 0) + 0.005 {
                progress[engine.id] = value
                publish()
            }
        }
        var problem: Problem?
        do {
            try await store.fetch([engine.package]) { sink.yield($0) }
            // Afterwards: with the weights in the folder nobody deletes it any more.
            if engine.needsLlama { try await llama.fetch() }
        } catch {
            problem = error as? Problem ?? .unexpected(detail: "speech model")
        }
        sink.finish()
        await showing.value
        downloads[engine.id] = nil
        progress[engine.id] = nil
        if !Task.isCancelled { failures[engine.id] = problem }
        publish()
        if problem == nil, !Task.isCancelled { try? await settle() }
    }

    // MARK: The one in use

    /// The chosen one if it can be used, otherwise the one that already is, otherwise the standard.
    private var target: SpeechEngine {
        isComplete(chosen) && !broken.contains(chosen.id) ? chosen : inUse?.engine ?? standard
    }

    /// Loads until the right one is in use.
    private func settle() async throws { try await settled()?.value }

    /// A task of its own: whoever waits for it may give up, but others wait too. Nil if nothing listens.
    private func settled() -> Task<Void, any Error>? {
        guard isNeeded else { return nil }
        let task =
            settling
            ?? Task {
                defer { settling = nil }
                while isNeeded, inUse?.engine.id != target.id { try await change(to: target) }
            }
        settling = task
        return task
    }

    private func change(to engine: SpeechEngine) async throws {
        do {
            let new = try await load(engine)
            let old = inUse
            inUse = InUse(engine: engine, number: recognizer.set(new), stop: new.stop)
            publish()
            await old?.stop()
        } catch {
            guard engine.id != standard.id else { throw error }
            HearingLog.speechModelFailed(engine.id)
            // Damaged files are gone by now and are downloaded again.
            if isComplete(engine) { broken.insert(engine.id) } else { startDownload(engine) }
            publish()
        }
    }

    private func load(_ engine: SpeechEngine) async throws -> RunningRecognizer {
        // Nothing to do unless a file is gone.
        try await store.fetch([engine.package]) { _ in }
        do {
            return try await engine.start(folder, store.location(of: engine.package))
        } catch {
            await store.removeDamaged(in: engine.package)
            throw error as? Problem ?? Problem.unavailable(service: ModelPart.service)
        }
    }

    /// The one with this number failed while it was in use.
    private func replace(_ number: Int) async -> Bool {
        if let failed = inUse, failed.number == number {
            guard failed.engine.id != standard.id else { return false }
            HearingLog.speechModelFailed(failed.engine.id)
            broken.insert(failed.engine.id)
            inUse = nil
            publish()
            await failed.stop()
        }
        do { try await settle() } catch { return false }
        return inUse != nil
    }

    private func publish() {
        snapshot.send(
            SpeechModelsSnapshot(
                entries: engines.map { .init($0.model, state(of: $0)) }, standard: standard.id, chosen: chosen.id,
                inUse: inUse?.engine.id))
    }

    private func state(of engine: SpeechEngine) -> SpeechModelState {
        if let part = progress[engine.id] { return .downloading(part) }
        if let problem = failures[engine.id] { return .failed(problem) }
        guard isComplete(engine) else { return .absent }
        return broken.contains(engine.id) ? .broken : .ready
    }
}

extension SpeechEngine {
    var id: String { model.id }
}
