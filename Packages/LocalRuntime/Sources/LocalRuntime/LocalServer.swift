import Core
import Foundation
import Synchronization

/// The program that holds the model in memory and answers on a port of this Mac that only it and Gallium know. It ends
/// with Gallium, however that ends.
public final class LocalServer: Sendable {
    private struct State {
        /// Known as soon as the program listens.
        var port: Int?
        var isGone = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    /// Runs the program that follows and ends it when the input closes. macOS closes it with the last process that
    /// holds the other end, so this also works after a crash or a kill of Gallium.
    private static let keeper = """
        exec 3<&0
        "$@" </dev/null 3<&- &
        child=$!
        { read -r _ <&3; kill "$child"; sleep 2; kill -9 "$child"; } >/dev/null 2>&1 &
        guard=$!
        exec 3<&-
        wait "$child"
        kill "$guard" 2>/dev/null
        """

    private let process = Process()
    private let input = Pipe()
    private let state = Mutex(State())
    private let key: String
    private let service: String
    private let session: URLSession

    /// - Parameter arguments: Where the program listens is added to them.
    /// - Parameter service: How the model is called in a `Problem`.
    public convenience init(_ program: URL, arguments: [String], service: String) throws {
        try self.init(program, arguments: arguments, service: service, port: nil)
    }

    package init(_ program: URL, arguments: [String], service: String, port: Int?) throws {
        self.service = service
        state.withLock { $0.port = port }
        key = Self.randomKey()
        let configuration = URLSessionConfiguration.ephemeral
        // Never through a proxy: this must not leave the Mac.
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)

        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments =
            ["-c", Self.keeper, "gallium-model", program.path(percentEncoded: false)] + arguments
            + ["--host", "127.0.0.1", "--port", "0"]
        // Not as an argument, because everybody on the Mac can read those. Nothing of Gallium's own environment.
        process.environment = [
            "LLAMA_API_KEY": key, "PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(),
            "TMPDIR": NSTemporaryDirectory(),
        ]
        process.standardInput = input
        // It says what stands in the model file, which may come from anybody.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // Another program that Gallium starts must not keep this end open.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        process.terminationHandler = { [weak self] _ in self?.ended() }
        try process.run()
    }

    deinit { stop() }

    private static func randomKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(generator.next(), radix: 16) }.joined(separator: "-")
    }

    public var isGone: Bool { state.withLock { $0.isGone } }

    /// Returns at once; the program is gone within two seconds.
    public func stop() {
        try? input.fileHandleForWriting.close()
        session.invalidateAndCancel()
    }

    public func waitUntilGone() async {
        await withCheckedContinuation { continuation in
            let isGone = state.withLock { state in
                if !state.isGone { state.waiting.append(continuation) }
                return state.isGone
            }
            if isGone { continuation.resume() }
        }
    }

    private func ended() {
        let waiting = state.withLock { state in
            state.isGone = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for continuation in waiting { continuation.resume() }
        stop()
    }

    private var port: Int? {
        if let port = state.withLock({ $0.port }) { return port }
        let port = Self.port(ofChildrenOf: process.processIdentifier)
        state.withLock { $0.port = port }
        return port
    }

    /// Where a child of this process listens. macOS chooses the port and is asked for it. What the program writes may
    /// come from the model file, and a port chosen here could be taken by somebody else before the program has it.
    static func port(ofChildrenOf parent: pid_t) -> Int? {
        var children = [pid_t](repeating: 0, count: 16)
        let size = Int32(children.count * MemoryLayout<pid_t>.size)
        let count = proc_listchildpids(parent, &children, size)
        for child in children.prefix(max(0, Int(count))) {
            if let port = port(of: child) { return port }
        }
        return nil
    }

    private static func port(of process: pid_t) -> Int? {
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: 1024)
        let bytes = proc_pidinfo(
            process, PROC_PIDLISTFDS, 0, &files, Int32(files.count * MemoryLayout<proc_fdinfo>.stride))
        for file in files.prefix(max(0, Int(bytes)) / MemoryLayout<proc_fdinfo>.stride)
        where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(process, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                info.psi.soi_kind == SOCKINFO_TCP, info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN
            else { continue }
            return Int(UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped)
        }
        return nil
    }

    /// Returns when the model can answer.
    public func waitUntilReady(_ limit: Duration) async throws {
        let giveUp = ContinuousClock.now + limit
        while .now < giveUp, !isGone {
            if let answer = try? await send("health", nil, limit: .seconds(1)), answer.status == 200 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Problem.unavailable(service: service)
    }

    public func ask(_ question: some Encodable, limit: Duration) async throws -> Data {
        let answer = try await send("completion", try JSONEncoder().encode(question), limit: limit)
        guard answer.status == 200 else { throw Problem.unavailable(service: service) }
        return answer.body
    }

    /// Writes down what is said. The program asks every model in the way that model was made for.
    /// - Parameter wave: A whole WAV file.
    /// - Parameter longest: The most tokens of an answer.
    public func transcribe(_ wave: Data, longest: Int, limit: Duration) async throws -> String {
        struct Answer: Decodable { let text: String }
        let border = "gallium-\(UUID().uuidString)"
        var form = Data()
        func add(_ name: String, _ value: Data, _ more: String = "") {
            form += Data("--\(border)\r\nContent-Disposition: form-data; name=\"\(name)\"\(more)\r\n\r\n".utf8)
            form += value + Data("\r\n".utf8)
        }
        for (name, value) in [("response_format", "json"), ("temperature", "0"), ("max_tokens", "\(longest)")] {
            add(name, Data(value.utf8))
        }
        add("file", wave, "; filename=\"speech.wav\"\r\nContent-Type: audio/wav")
        form += Data("--\(border)--\r\n".utf8)
        let answer = try await send(
            "v1/audio/transcriptions", form, type: "multipart/form-data; boundary=\(border)", limit: limit)
        guard answer.status == 200, let text = try? JSONDecoder().decode(Answer.self, from: answer.body).text else {
            throw Problem.unavailable(service: service)
        }
        return text
    }

    private func send(
        _ path: String, _ body: Data?, type: String = "application/json", limit: Duration
    ) async throws -> (body: Data, status: Int) {
        guard let port, let url = URL(string: "http://127.0.0.1:\(port)/\(path)") else {
            throw Problem.unavailable(service: service)
        }
        var request = URLRequest(url: url, timeoutInterval: limit / .seconds(1))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
