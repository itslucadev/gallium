import Core
import Foundation
import Synchronization

/// The program that holds the model in memory and answers on a port of this Mac that only it and Gallium know. It ends
/// with Gallium, however that ends.
public final class LocalServer: Sendable {
    private struct State {
        var output = Data()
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

    /// Stands for the sound or picture in a prompt.
    public static let mediaMarker = "<__media__>"

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let state = Mutex(State())
    private let key: String
    private let service: String
    private let session: URLSession

    /// - Parameter service: How the model is called in a `Problem`.
    public init(_ program: URL, arguments: [String], service: String) throws {
        self.service = service
        key = Self.randomKey()
        let configuration = URLSessionConfiguration.ephemeral
        // Never through a proxy: this must not leave the Mac.
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)

        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments =
            ["-c", Self.keeper, "gallium-local-model", program.path(percentEncoded: false)] + arguments
        // Not as an argument, because everybody on the Mac can read those. Nothing of Gallium's own environment.
        process.environment = [
            "LLAMA_API_KEY": key, "LLAMA_MEDIA_MARKER": Self.mediaMarker, "PATH": "/usr/bin:/bin",
            "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
        ]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        // Another program that Gallium starts must not keep this end open.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { self?.read(data) }
        }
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

    /// macOS chooses the port, and the program tells it. After that its output is thrown away: it is nobody's business.
    private func read(_ data: Data) {
        state.withLock { state in
            guard state.port == nil, state.output.count < 1 << 20 else { return }
            state.output += data
            guard let text = String(data: state.output, encoding: .utf8),
                let match = text.firstMatch(of: /listening on http:\/\/127\.0\.0\.1:(\d+)\s/)
            else { return }
            state.port = Int(match.1)
            state.output = Data()
        }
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

    private func send(_ path: String, _ body: Data?, limit: Duration) async throws -> (body: Data, status: Int) {
        guard let port = state.withLock({ $0.port }), let url = URL(string: "http://127.0.0.1:\(port)/\(path)") else {
            throw Problem.unavailable(service: service)
        }
        var request = URLRequest(url: url, timeoutInterval: limit / .seconds(1))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
