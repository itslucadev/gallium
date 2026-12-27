import Core
import Foundation
import Models

/// Keeps one agent process for the current conversation and makes sure that nothing of it stays behind.
actor AgentHost {
    struct Limits: Sendable {
        /// From the start of the process until it is ready.
        var start = Duration.seconds(45)
        /// Without a word from the agent while no tool is running.
        var silence = Duration.seconds(120)
        /// After a turn, until the process is ended to free its memory.
        var idle = Duration.seconds(300)
    }

    private struct Live: Sendable {
        let conversation: UUID
        let instructions: String
        let model: String
        let session: any AgentSession
        let parts: Parts
        var known = 0
    }

    /// Everything that has to go when the agent goes.
    private struct Parts: Sendable {
        let folder: AgentFolder
        let desk: ToolDesk
        let server: MCPServer?
        let process: AgentProcess

        func end() async {
            process.terminate()
            await desk.close()
            await process.waitUntilGone()
            await server?.stop()
            folder.remove()
        }
    }

    nonisolated let driver: any AgentDriver
    private let installation: AgentInstallation
    private let limits: Limits
    private let isOnline: @Sendable () async -> Bool

    private var live: Live?
    private var idle: Task<Void, Never>?
    private var active: (task: Task<Void, any Error>, isTurn: Bool)?

    init(
        _ driver: any AgentDriver, installation: AgentInstallation = AgentInstallation(), limits: Limits = Limits(),
        isOnline: @escaping @Sendable () async -> Bool = Connectivity.isOnline
    ) {
        self.driver = driver
        self.installation = installation
        self.limits = limits
        self.isOnline = isOnline
        AgentFolder.removeLeftovers()
    }

    /// Runs one turn; a turn that is still running is ended first. Throws a `Problem` or `CancellationError`.
    func run(_ turn: Turn, tools: any Toolbox, emit: @escaping @Sendable (AgentEvent) -> Void) async throws {
        try await inOrder(isTurn: true) { try await self.take(turn, tools: tools, emit: emit) }
    }

    func prepare(conversation: UUID, instructions: String, model: String?) async {
        // Never disturbs a turn.
        guard active?.isTurn != true else { return }
        try? await inOrder(isTurn: false) {
            try await self.connect(conversation: conversation, instructions: instructions, model: model)
        }
    }

    func stop() async {
        active?.task.cancel()
        _ = await active?.task.result
        await end()
    }

    func status() async -> AgentStatus {
        guard installation.find(driver.executableNames) != nil else { return .notInstalled }
        guard let answer = await ask(driver.statusArguments) else { return .signedOut }
        return driver.status(exitCode: answer.exitCode, output: answer.output + answer.errors)
    }

    /// The models to choose from; empty if the agent does not say.
    func models() async -> [String] {
        let arguments = driver.modelArguments
        let output = arguments.isEmpty ? "" : await ask(arguments)?.output ?? ""
        return driver.models(output: output).filter(Self.isUsable)
    }

    /// Runs a command of the agent that answers and ends.
    private func ask(_ arguments: [String]) async -> (exitCode: Int32?, output: String, errors: String)? {
        guard let executable = installation.find(driver.executableNames), let folder = try? AgentFolder() else {
            return nil
        }
        defer { folder.remove() }
        let command = AgentCommand(
            executable: executable, arguments: arguments, environment: installation.environment(for: executable),
            folder: folder.work)
        guard let process = try? AgentProcess(command) else { return nil }
        let clock = Task {
            try await Task.sleep(for: .seconds(15))
            process.terminate()
        }
        var output = Data()
        for await line in process.lines { output += line + Data([0x0A]) }
        process.terminate()
        await process.waitUntilGone()
        clock.cancel()
        return (process.exitCode, String(decoding: output, as: UTF8.self), process.errorText)
    }

    /// It becomes an argument, so it must not be able to pass for an option.
    private static func isUsable(model: String) -> Bool {
        model.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._:\/\[\]-]{0,127}/) != nil
    }

    // MARK: Turns

    private func inOrder(isTurn: Bool, _ work: @escaping @Sendable () async throws -> Void) async throws {
        let previous = active
        // A start that was prepared is waited for; a turn is replaced.
        if previous?.isTurn == true { previous?.task.cancel() }
        let task = Task {
            _ = await previous?.task.result
            try Task.checkCancellation()
            try await work()
        }
        active = (task, isTurn)
        defer { if active?.task == task { active = nil } }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func take(_ turn: Turn, tools: any Toolbox, emit: @escaping @Sendable (AgentEvent) -> Void) async throws {
        try await connect(conversation: turn.conversation, instructions: turn.instructions, model: turn.model)
        guard let live else { throw CancellationError() }
        idle?.cancel()
        let (process, desk) = (live.parts.process, live.parts.desk)
        await desk.open(tools)
        let guardian = Task { [limits] in await Self.watch(process, desk, silence: limits.silence) }
        defer { guardian.cancel() }
        do {
            try await withTaskCancellationHandler {
                try await live.session.run(AgentPrompt(turn.messages, known: live.known), emit: emit)
            } onCancel: {
                process.terminate()
            }
            try Task.checkCancellation()
        } catch {
            await end()
            throw await explain(error, process)
        }
        await desk.close()
        // The answer follows as the next message of the conversation.
        self.live?.known = turn.messages.count + 1
        endWhenIdle()
    }

    /// Ends an agent that hangs. The turn then fails like after a crash.
    private static func watch(_ process: AgentProcess, _ desk: ToolDesk, silence: Duration) async {
        let started = ContinuousClock.now
        while !Task.isCancelled {
            var rest = silence
            if let idleSince = await desk.idleSince {
                rest = silence - max(started, process.lastOutput, idleSince).duration(to: .now)
            }
            if rest <= .zero { return process.terminate() }
            try? await Task.sleep(for: rest)
        }
    }

    // MARK: Starting and ending

    private func connect(conversation: UUID, instructions: String, model: String?) async throws {
        let model = model ?? driver.provider.defaultModel ?? ""
        if let live {
            if live.conversation == conversation, live.instructions == instructions, live.model == model,
                !live.parts.process.isGone
            {
                return
            }
            await end()
        }
        guard Self.isUsable(model: model) else { throw Problem.unexpected(detail: "unusable model name") }
        guard let executable = installation.find(driver.executableNames) else {
            throw Problem.notSignedIn(service: driver.provider.name)
        }
        let began = ContinuousClock.now
        let (parts, setup) = try await start(executable, instructions: instructions, model: model)
        do {
            let clock = Task { [limits] in
                try await Task.sleep(for: limits.start)
                parts.process.terminate()
            }
            defer { clock.cancel() }
            let session = try await withTaskCancellationHandler {
                try await driver.connect(parts.process, setup)
            } onCancel: {
                parts.process.terminate()
            }
            try Task.checkCancellation()
            live = Live(
                conversation: conversation, instructions: instructions, model: model, session: session, parts: parts)
            AgentTiming.started(after: .now - began)
            endWhenIdle()
        } catch {
            let ended = await explain(error, parts.process)
            await parts.end()
            throw ended
        }
    }

    private func start(_ executable: URL, instructions: String, model: String) async throws -> (Parts, AgentSetup) {
        let folder: AgentFolder
        do {
            folder = try AgentFolder()
        } catch {
            throw Problem.unexpected(detail: "no temporary folder")
        }
        let desk = ToolDesk()
        var server: MCPServer?
        do {
            if driver.usesToolServer {
                server = try MCPServer(desk: desk)
                try await server?.start()
            }
            var access: AgentSetup.Server?
            if let server { access = .init(address: await server.address, secret: server.secret) }
            let setup = AgentSetup(
                instructions: instructions, model: model, folder: folder, desk: desk, server: access)
            let launch = try driver.launch(setup)
            let command = AgentCommand(
                executable: executable, arguments: launch.arguments,
                environment: installation.environment(for: executable).merging(launch.environment) { $1 },
                folder: folder.work)
            let process = try AgentProcess(command)
            return (Parts(folder: folder, desk: desk, server: server, process: process), setup)
        } catch {
            await server?.stop()
            folder.remove()
            throw error as? Problem ?? .unexpected(detail: "\(driver.provider.name) did not start")
        }
    }

    private func end() async {
        idle?.cancel()
        let ending = live
        live = nil
        await ending?.parts.end()
    }

    private func endWhenIdle() {
        idle?.cancel()
        idle = Task { [limits] in
            guard (try? await Task.sleep(for: limits.idle)) != nil else { return }
            await self.endUnlessBusy()
        }
    }

    private func endUnlessBusy() async {
        guard active == nil else { return }
        try? await inOrder(isTurn: false) { await self.end() }
    }

    private func explain(_ error: any Error, _ process: AgentProcess) async -> any Error {
        if Task.isCancelled || error is CancellationError { return CancellationError() }
        let service = driver.provider.name
        let problem: Problem
        switch error {
        case let known as Problem: problem = known
        case let answer as RPCError:
            // -32000 is what ACP agents answer when nobody is signed in.
            let general = Problem(service: service, status: nil, text: answer.text).forSignIn
            let isSignIn = answer.code == -32000 && general == .unavailable(service: service)
            problem = isSignIn ? .notSignedIn(service: service) : general
        default:
            problem = Problem(service: service, status: nil, text: process.errorText).forSignIn
        }
        if case .unavailable = problem, !(await isOnline()) { return Problem.offline }
        return problem
    }
}
