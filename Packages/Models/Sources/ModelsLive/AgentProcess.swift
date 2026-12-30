import Darwin
import Foundation
import Synchronization

/// What to start.
struct AgentCommand: Sendable {
    var executable: URL
    var arguments: [String]
    var environment: [String: String]
    var folder: URL
}

/// A running agent that speaks one JSON value per line. It leads its own process group, and whatever ends it - a
/// request, a crash or cancelling - ends the whole group.
final class AgentProcess: Sendable {
    private struct State {
        var isGone = false
        var exitCode: Int32?
        var isEnding = false
        var isInputClosed = false
        var strays: [Stray] = []
        var waiting: [CheckedContinuation<Void, Never>] = []
        var lastOutput = ContinuousClock.now
        var errors = Data()
    }

    /// A descendant that left the process group.
    private struct Stray { let id, group: pid_t }

    /// A longer line is no message but a fault.
    private static let longestLine = 64 << 20
    private static let grace = DispatchTimeInterval.milliseconds(700)

    let id: pid_t
    /// Standard output line by line; ends with the process.
    let lines: AsyncStream<Data>

    private let lineSink: AsyncStream<Data>.Continuation
    private let input: Int32
    private let inputQueue = DispatchQueue(label: "app.getgallium.agent.input")
    private let state = Mutex(State())

    init(_ command: AgentCommand) throws {
        let (input, output, errors) = (try Pipe(), try Pipe(), try Pipe())
        do {
            id = try Self.spawn(command, input: input.read, output: output.write, errors: errors.write)
        } catch {
            for pipe in [input, output, errors] { pipe.close() }
            throw error
        }
        for end in [input.read, output.write, errors.write] { close(end) }
        self.input = input.write
        // Writing to an agent that is gone must be an error, not a signal that ends Gallium.
        _ = fcntl(input.write, F_SETNOSIGPIPE, 1)
        (lines, lineSink) = AsyncStream.makeStream()

        Thread.detachNewThread { [self] in readLines(output.read) }
        Thread.detachNewThread { [self] in readErrors(errors.read) }
        Thread.detachNewThread { [self] in waitForExit() }
    }

    var isGone: Bool { state.withLock { $0.isGone } }
    var exitCode: Int32? { state.withLock { $0.exitCode } }
    /// When the agent last said anything.
    var lastOutput: ContinuousClock.Instant { state.withLock { $0.lastOutput } }
    /// The end of standard error. It may hold user content, so it is only searched for known causes, never logged.
    var errorText: String { state.withLock { String(decoding: $0.errors, as: UTF8.self) } }

    /// Sends one line. A failure shows as the end of `lines`.
    func send(_ line: Data) {
        inputQueue.async { [self] in
            guard state.withLock({ !$0.isInputClosed }) else { return }
            (line + Data([0x0A])).withUnsafeBytes { bytes in
                var rest = bytes[...]
                while !rest.isEmpty {
                    let count = Darwin.write(input, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { return }
                    rest = rest.dropFirst(count)
                }
            }
        }
    }

    /// Tells the agent that nothing more will come.
    func closeInput() {
        inputQueue.async { [self] in
            let isFirst = state.withLock { state in
                defer { state.isInputClosed = true }
                return !state.isInputClosed
            }
            guard isFirst else { return }
            close(input)
        }
    }

    /// Asks the process group to end and makes sure of it shortly after. Returns at once.
    func terminate() {
        let isFirst = state.withLock { state in
            guard !state.isGone, !state.isEnding else { return false }
            state.isEnding = true
            state.strays = Self.strays(of: id)
            signal(SIGTERM, state)
            return true
        }
        guard isFirst else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.grace) { [self] in
            state.withLock { state in
                if !state.isGone { signal(SIGKILL, state) }
            }
        }
    }

    /// Returns when no process of the group is left.
    func waitUntilGone() async {
        await withCheckedContinuation { continuation in
            let isGone = state.withLock { state in
                if !state.isGone { state.waiting.append(continuation) }
                return state.isGone
            }
            if isGone { continuation.resume() }
        }
    }

    // MARK: Ending

    /// Only while the leader is not reaped: until then its number, and so the group's, cannot be reused.
    private func signal(_ number: Int32, _ state: State) {
        kill(-id, number)
        for stray in state.strays where getpgid(stray.id) == stray.group { kill(stray.id, number) }
    }

    private func waitForExit() {
        var info = siginfo_t()
        while waitid(P_PID, id_t(id), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
        let waiting = state.withLock { state in
            signal(SIGKILL, state)
            var status: Int32 = 0
            while waitpid(id, &status, 0) < 0, errno == EINTR {}
            state.exitCode = status & 0x7f == 0 ? (status >> 8) & 0xff : nil
            state.isGone = true
            defer { state.waiting = [] }
            return state.waiting
        }
        closeInput()
        for continuation in waiting { continuation.resume() }
        // Normally the output has ended by now; a stray holding it open must not keep a turn waiting.
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.grace) { [lineSink] in lineSink.finish() }
    }

    private static func strays(of leader: pid_t) -> [Stray] {
        var found: [Stray] = []
        var parents = [leader]
        var seen: Set<pid_t> = [leader]
        while let parent = parents.popLast() {
            var children = [pid_t](repeating: 0, count: 256)
            let count = proc_listchildpids(parent, &children, Int32(children.count * MemoryLayout<pid_t>.stride))
            for child in children.prefix(Int(max(0, count))) where child > 1 && seen.insert(child).inserted {
                parents.append(child)
                let group = getpgid(child)
                if group > 0, group != leader { found.append(Stray(id: child, group: group)) }
            }
        }
        return found
    }

    // MARK: Reading

    private func readLines(_ file: Int32) {
        var rest = Data()
        read(file) { chunk in
            state.withLock { $0.lastOutput = .now }
            var start = chunk.startIndex
            while let end = chunk[start...].firstIndex(of: 0x0A) {
                lineSink.yield(rest + chunk[start..<end])
                rest = Data()
                start = end + 1
            }
            rest += chunk[start...]
            if rest.count > Self.longestLine {
                rest = Data()
                terminate()
            }
        }
        if !rest.isEmpty { lineSink.yield(rest) }
        lineSink.finish()
    }

    private func readErrors(_ file: Int32) {
        read(file) { chunk in
            state.withLock { $0.errors = Data(($0.errors + chunk).suffix(8192)) }
        }
    }

    private func read(_ file: Int32, _ handle: (Data) -> Void) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(file, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            handle(Data(buffer.prefix(count)))
        }
        close(file)
    }

    // MARK: Starting

    private struct Pipe {
        let read, write: Int32

        init() throws {
            var ends: [Int32] = [0, 0]
            guard pipe(&ends) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EMFILE) }
            (read, write) = (ends[0], ends[1])
            for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        }

        func close() {
            Darwin.close(read)
            Darwin.close(write)
        }
    }

    /// Foundation's `Process` cannot start a process group, so this uses the system call directly.
    private static func spawn(_ command: AgentCommand, input: Int32, output: Int32, errors: Int32) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input, 0)
        posix_spawn_file_actions_adddup2(&actions, output, 1)
        posix_spawn_file_actions_adddup2(&actions, errors, 2)
        posix_spawn_file_actions_addchdir(&actions, command.folder.path(percentEncoded: false))

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var (all, none) = (sigset_t(), sigset_t())
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setpgroup(&attributes, 0)
        // No other open file of Gallium reaches the agent.
        let flags =
            POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
        posix_spawnattr_setflags(&attributes, Int16(flags))

        let path = command.executable.path(percentEncoded: false)
        let environment = command.environment.map { "\($0.key)=\($0.value)" }
        var id: pid_t = 0
        let result = withCStrings([path] + command.arguments) { arguments in
            withCStrings(environment) { environment in
                posix_spawn(&id, path, &actions, &attributes, arguments, environment)
            }
        }
        guard result == 0 else { throw POSIXError(.init(rawValue: result) ?? .ENOEXEC) }
        return id
    }

    private static func withCStrings<Result>(
        _ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> Result
    ) -> Result {
        let pointers = strings.map { strdup($0) }
        defer { for pointer in pointers { free(pointer) } }
        return body(pointers + [nil])
    }
}
