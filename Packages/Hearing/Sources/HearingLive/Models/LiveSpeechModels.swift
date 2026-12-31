import Core
import Downloads
import Foundation
import Hearing
import LocalRuntime

/// Downloads the speech models, loads the chosen one and falls back to the standard if it fails. Speech is understood
/// all the time: the old one goes only when the new one is ready.
public actor LiveSpeechModels: SpeechModelControl {
    private struct Finding {
        let offer: SpeechModelOffer
        let models: [String: AddedModel]
    }

    private struct InUse {
        let engine: SpeechEngine
        let number: Int
        let stop: @Sendable () async -> Void
    }

    private let folder: URL
    /// The first one is the standard. Those the user added come last.
    private var engines: [SpeechEngine]
    private let store: ModelStore
    private let server: HuggingFace
    private let formats: [SpeechFormat]
    private let list: AddedModels
    private var added: [AddedModel]
    /// What was found last. Only this can be added.
    private var found: Finding?
    /// For the trial of added models.
    private let trial: SpeechTrial
    /// For loading any model but the standard.
    private let patience: Duration
    private let snapshot: Broadcast<SpeechModelsSnapshot>
    /// What hearing gets, whichever model is in use.
    private let recognizer = SwitchingRecognizer()

    private var chosen: SpeechEngine {
        didSet { if chosen.id != oldValue.id { giveUpLoading?() } }
    }
    private var inUse: InUse?
    /// Something listens, so one has to be in memory.
    private var isNeeded = false
    private var settling: Task<Void, any Error>?
    /// Stops waiting for a model that is not the standard. The next choice must not wait for it.
    private var giveUpLoading: (@Sendable () -> Void)?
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

    init(
        chosen id: String?, folder: URL, engines offered: [SpeechEngine], store: ModelStore? = nil,
        server: HuggingFace = HuggingFace(), formats: [SpeechFormat] = SpeechFormat.all,
        trial: SpeechTrial = SpeechTrial(), patience: Duration = .seconds(15 * 60)
    ) {
        let store = store ?? ModelStore(folder: folder, service: ModelPart.service)
        let list = AddedModels(folder: folder, name: "added-speech-models")
        let added = list.load()
        let engines = offered + added.compactMap { SpeechEngine($0, formats) }
        let chosen = engines.first { $0.id == id } ?? engines[0]
        self.folder = folder
        self.engines = engines
        self.store = store
        self.server = server
        self.formats = formats
        self.list = list
        self.added = added
        self.trial = trial
        self.patience = patience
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
        // It may just be in use for a last moment.
        try? await settling?.value
        guard inUse?.engine.id != id else { return publish() }
        downloads[id]?.cancel()
        await downloads[id]?.value
        // Chosen again meanwhile.
        guard chosen.id != id else { return fetchMissing() }
        failures[id] = nil
        broken.remove(id)
        do {
            // First, so that nobody can choose it while its files go.
            try forget(id)
            try await store.remove(engine.package)
            if engine.needsLlama { try await llama.removeIfUnused() }
        } catch {
            failures[id] = .unexpected(detail: "speech model not removed")
        }
        publish()
    }

    public func stop() async {
        isNeeded = false
        giveUpLoading?()
        for download in downloads.values { download.cancel() }
        try? await settling?.value
        await inUse?.stop()
    }

    // MARK: Added by the user

    public func look(at address: String) async throws -> SpeechModelOffer {
        do {
            let address = try ModelAddress(address)
            let repository = try await server.repository(at: address)
            for format in formats {
                let variants = try await format.variants(repository, server)
                guard !variants.isEmpty else { continue }
                return offer(Self.meant(by: address, of: variants), format, repository)
            }
            throw SpeechModelRefusal.unsupported(
                found: SpeechFormat.name(of: repository.files), supported: formats.map(\.name))
        } catch let error as SpeechModelRefusal {
            throw error
        } catch ModelAddress.Refusal.notHuggingFace {
            throw SpeechModelRefusal.notHuggingFace
        } catch is ModelAddress.Refusal {
            throw SpeechModelRefusal.notAnAddress
        } catch let error as HuggingFace.Refusal {
            throw error == .needsSignIn ? SpeechModelRefusal.needsSignIn : .notFound
        } catch {
            try Task.checkCancellation()
            throw SpeechModelRefusal.problem(error as? Problem ?? .unexpected(detail: "speech model address"))
        }
    }

    /// Only those in the folder or with the file of the address, if it names one that belongs to a model.
    private static func meant(by address: ModelAddress, of all: [SpeechFormat.Variant]) -> [SpeechFormat.Variant] {
        guard let path = address.path else { return all }
        let some = all.filter { $0.files.contains { $0.path == path || $0.path.hasPrefix(path + "/") } }
        return some.isEmpty ? all : some
    }

    private func offer(
        _ variants: [SpeechFormat.Variant], _ format: SpeechFormat, _ repository: RemoteRepository
    ) -> SpeechModelOffer {
        let title = repository.repository.split(separator: "/").last.map(String.init) ?? repository.repository
        let models = variants.map { variant in
            AddedModel(
                from: repository, variant: variant.path, name: variant.name ?? title, format: format.id,
                files: variant.files)
        }
        let llama = format.needsLlama && !llama.isComplete ? LlamaProgram.package.size : 0
        let offer = SpeechModelOffer(
            repository: repository.repository, commit: repository.commit, license: repository.license,
            format: format.name,
            variants: models.map { .init(id: $0.id, name: $0.name, size: $0.package.size + llama) },
            freeSpace: store.freeSpace)
        found = Finding(offer: offer, models: Dictionary(models.map { ($0.id, $0) }) { first, _ in first })
        return offer
    }

    public func add(_ variant: SpeechModelOffer.Variant, of offer: SpeechModelOffer) throws -> String {
        guard let found, found.offer == offer, let model = found.models[variant.id],
            let engine = SpeechEngine(model, formats)
        else { throw SpeechModelRefusal.problem(.unexpected(detail: "speech model not offered")) }
        guard !engines.contains(where: { $0.id == model.id }) else { return model.id }
        do { try list.save(added + [model]) } catch {
            throw SpeechModelRefusal.problem(.unexpected(detail: "list of speech models"))
        }
        added.append(model)
        engines.append(engine)
        publish()
        return model.id
    }

    private func forget(_ id: String) throws {
        guard added.contains(where: { $0.id == id }) else { return }
        try list.save(added.filter { $0.id != id })
        added.removeAll { $0.id == id }
        engines.removeAll { $0.id == id }
    }

    /// Changes what is known about an added model. Without room on the disk it is asked again next time.
    private func update(_ id: String, _ change: (inout AddedModel) -> Void) {
        guard let index = added.firstIndex(where: { $0.id == id }) else { return }
        change(&added[index])
        try? list.save(added)
        guard let place = engines.firstIndex(where: { $0.id == id }), let engine = SpeechEngine(added[index], formats)
        else {
            return
        }
        engines[place] = engine
        if chosen.id == id { chosen = engine }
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
            if engine.model.origin != nil {
                let files = try await store.sealed(engine.package)
                update(engine.id) { $0.files = files }
            }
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
        } catch is GivenUp {
            // Something else was chosen meanwhile.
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
            let isNew = added.contains { $0.id == engine.id && !$0.isTried }
            let new = try await start(engine, isNew ? trial : nil)
            if isNew { update(engine.id) { $0.isTried = true } }
            return new
        } catch let error as GivenUp {
            throw error
        } catch {
            await store.removeDamaged(in: engine.package)
            throw error as? Problem ?? Problem.unavailable(service: ModelPart.service)
        }
    }

    private struct GivenUp: Error {}

    /// The Neural Engine prepares a new model for minutes and cannot be interrupted. What comes after nobody waits any
    /// more is stopped.
    private func start(_ engine: SpeechEngine, _ trial: SpeechTrial?) async throws -> RunningRecognizer {
        let place = store.location(of: engine.package)
        guard engine.id != standard.id else { return try await engine.start(folder, place) }
        let starting = Task { [folder] in
            let new = try await engine.start(folder, place)
            do { try await trial?.run(new.recognizer) } catch {
                await new.stop()
                throw error
            }
            return new
        }
        let (results, sink) = AsyncStream<Result<RunningRecognizer, any Error>>.makeStream(
            bufferingPolicy: .bufferingOldest(1))
        Task { sink.yield(await starting.result) }
        let limit = Task { [patience] in
            try await Task.sleep(for: patience)
            sink.yield(.failure(Problem.unavailable(service: ModelPart.service)))
        }
        giveUpLoading = { sink.yield(.failure(GivenUp())) }
        defer {
            limit.cancel()
            giveUpLoading = nil
        }
        // Something changed before anybody could be told.
        if chosen.id != engine.id || !isNeeded { giveUpLoading?() }
        for await result in results {
            if case .failure = result { Task { await (try? starting.value)?.stop() } }
            return try result.get()
        }
        throw GivenUp()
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
