import Core
import Dispatch
import Foundation
import LocalModel
import LocalRuntime
import Synchronization

/// The model in a process of its own. It is loaded when somebody begins to speak, stays while Gallium is asked for
/// something, and leaves the memory after a while without: soon if the Mac is short of memory, and at once if that gets
/// critical. If it was loaded for talk that was not for Gallium, only a request to Gallium loads it again.
public actor LiveLocalModel: StepModel, LocalModelControl {
    struct Rules: Sendable {
        /// Longer, and the way over the main model is not much slower.
        var answerLimit = Duration.milliseconds(700)
        var readLimit = Duration.seconds(10)
        var loadLimit = Duration.seconds(60)
        var quiet = Duration.seconds(600)
        /// While macOS warns that memory gets short, which on a busy Mac it does often.
        var quietWhenShort = Duration.seconds(30)
        /// After the Mac ran short of memory or the program failed.
        var rest = Duration.seconds(300)
        /// About 1.5 GB are needed beside everything else.
        var memory = UInt64(8) << 30
        var longestAnswer = 40
    }

    enum Memory { case normal, short, critical }

    private let files: LocalModelFiles
    private let rules: Rules
    private let start: @Sendable (LocalModelFiles) async throws -> LocalServer
    private let clock = ContinuousClock()

    private var isOn = false
    private var state: LocalModelState { didSet { if state != oldValue { tell() } } }
    private var observers: [UUID: AsyncStream<LocalModelState>.Continuation] = [:]
    private var download: Task<Void, Never>?
    private var server: LocalServer?
    private var loading: Task<Void, Never>?
    private var lastList: [String]?
    private var unloading: Task<Void, Never>?
    /// Whether Gallium was asked for something since it was loaded.
    private var isNeeded = false
    private var mayLoadAhead = true
    private var restsUntil: ContinuousClock.Instant?
    private var isMemoryShort = false
    private var pressure: (any DispatchSourceMemoryPressure)?

    public init() {
        self.init(folder: .applicationSupportDirectory.appending(path: "Gallium/Models"))
    }

    /// `folder` is where the files are kept.
    public init(folder: URL) { self.init(files: LocalModelFiles(folder: folder)) }

    init(
        files: LocalModelFiles, rules: Rules = Rules(),
        start: @escaping @Sendable (LocalModelFiles) async throws -> LocalServer = LiveLocalModel.starter()
    ) {
        self.files = files
        self.rules = rules
        self.start = start
        state = files.isComplete ? .ready : .absent
    }

    // MARK: Files

    public func states() -> AsyncStream<LocalModelState> {
        let (stream, continuation) = AsyncStream<LocalModelState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.yield(state)
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.forget(id) } }
        return stream
    }

    private func forget(_ id: UUID) { observers[id] = nil }
    private func tell() { for observer in observers.values { observer.yield(state) } }

    public func setOn(_ isOn: Bool) async {
        self.isOn = isOn
        guard isOn else {
            await end()
            // Half a download is of no use to somebody who does not want it.
            if !self.isOn, !files.isComplete { await deleteFiles() }
            return
        }
        mayLoadAhead = true
        watchMemory()
        startDownload()
    }

    /// One at a time. One that is being cancelled starts the next one itself.
    private func startDownload() {
        guard download == nil else { return }
        if files.isComplete {
            state = .ready
        } else {
            state = .downloading(0)
            download = Task { await fetch() }
        }
    }

    public func remove() async {
        isOn = false
        await end()
        // Switched on again meanwhile.
        if !isOn { await deleteFiles() }
    }

    /// The part of a download that is here already stays for the next start.
    public func stop() async {
        isOn = false
        await end()
    }

    private func end() async {
        download?.cancel()
        await download?.value
        await unload()
    }

    private func deleteFiles() async {
        do {
            try await files.remove()
            state = .absent
        } catch {
            state = .failed(.unexpected(detail: "local model not removed"))
        }
        if isOn { startDownload() }
    }

    private func fetch() async {
        let (progress, sink) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let showing = Task {
            for await value in progress where value >= shownProgress + 0.005 { state = .downloading(value) }
        }
        var result: LocalModelState
        do {
            try await files.fetch { sink.yield($0) }
            result = files.isComplete ? .ready : .failed(.unexpected(detail: "local model"))
        } catch {
            result = Task.isCancelled ? .absent : .failed(error as? Problem ?? .unexpected(detail: "local model"))
        }
        sink.finish()
        await showing.value
        if result == .absent, files.isComplete { result = .ready }
        state = result
        download = nil
        if isOn, Task.isCancelled { startDownload() }
    }

    private var shownProgress: Double { if case .downloading(let value) = state { value } else { 0 } }

    // MARK: Asking

    public func read(_ list: [String]) async {
        guard mayLoadAhead || server != nil, let server = await running(), list != lastList else { return }
        lastList = list
        await read(list, server)
    }

    private func read(_ list: [String], _ server: LocalServer) async {
        // Nothing is wanted but that it knows the beginning.
        let question = StepQuestion(prompt: StepPrompt.beginning(list), length: 0)
        if (try? await server.ask(question, limit: rules.readLimit)) == nil, lastList == list { lastList = nil }
    }

    public func answer(_ request: String, on list: [String]) async -> StepAnswer? {
        // Waiting for it to load would take longer than the main model.
        guard isOn, let server, loading == nil, !server.isGone else { return nil }
        let question = StepQuestion(prompt: StepPrompt.whole(request, on: list), length: rules.longestAnswer)
        guard let data = try? await server.ask(question, limit: rules.answerLimit) else { return nil }
        return try? JSONDecoder().decode(StepReply.self, from: data).answer
    }

    public func wasNeeded() async {
        guard isOn else { return }
        (isNeeded, mayLoadAhead) = (true, true)
        if await running() != nil { startQuiet() }
    }

    // MARK: Memory

    /// The program with the model in memory. Loads it if that is allowed now.
    private func running() async -> LocalServer? {
        if server?.isGone == true {
            // It ended by itself. What made it crash may do so again.
            server = nil
            restsUntil = clock.now + rules.rest
        }
        if let loading { await loading.value } else if server == nil { await load() }
        return server?.isGone == false ? server : nil
    }

    private func load() async {
        guard isOn, state == .ready, ProcessInfo.processInfo.physicalMemory >= rules.memory,
            restsUntil.map({ $0 < clock.now }) ?? true
        else { return }
        let task = Task {
            lastList = nil
            do {
                let new = try await start(files)
                do { try await new.waitUntilReady(rules.loadLimit) } catch {
                    new.stop()
                    throw error
                }
                // Switched off meanwhile, or the memory was needed.
                if isOn, !Task.isCancelled {
                    server = new
                    startQuiet()
                } else {
                    new.stop()
                }
            } catch {
                if !Task.isCancelled { restsUntil = clock.now + rules.rest }
                // Something was damaged and is gone now.
                if isOn, !files.isComplete { startDownload() }
            }
            loading = nil
        }
        loading = task
        await task.value
    }

    /// It leaves the memory when this is over.
    private func startQuiet() {
        unloading?.cancel()
        unloading = Task { [quiet = isMemoryShort ? rules.quietWhenShort : rules.quiet] in
            guard (try? await Task.sleep(for: quiet)) != nil else { return }
            (mayLoadAhead, isNeeded) = (isNeeded, false)
            await unload()
        }
    }

    private func unload() async {
        loading?.cancel()
        await loading?.value
        let old = server
        server = nil
        lastList = nil
        old?.stop()
        await old?.waitUntilGone()
    }

    private func watchMemory() {
        guard pressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .all, queue: .global())
        source.setEventHandler { [weak self] in
            let data = source.data
            let level: Memory = data.contains(.critical) ? .critical : data.contains(.warning) ? .short : .normal
            Task { await self?.memoryIs(level) }
        }
        source.activate()
        pressure = source
    }

    func memoryIs(_ level: Memory) async {
        isMemoryShort = level != .normal
        guard level == .critical else {
            if server != nil { startQuiet() }
            return
        }
        restsUntil = clock.now + rules.rest
        await unload()
    }

    /// Whether the model is in memory, for tests.
    var isLoaded: Bool { server?.isGone == false }

    /// The weights are read once completely, the program before every start.
    private static func starter() -> @Sendable (LocalModelFiles) async throws -> LocalServer {
        let isChecked = Mutex(false)
        return { files in
            if !isChecked.withLock({ $0 }) {
                try await files.checkWeights()
                isChecked.withLock { $0 = true }
            }
            return try LocalServer(
                try await files.program(),
                arguments: [
                    "--model", files.weights.path(percentEncoded: false), "--host", "127.0.0.1", "--port", "0",
                    "--offline", "--no-ui", "--no-slots", "--ctx-size", "8192", "--parallel", "1", "--gpu-layers",
                    "99", "--batch-size", "1024", "--ubatch-size", "1024", "--cache-ram", "0",
                ], service: LocalModelFiles.service)
        }
    }
}
