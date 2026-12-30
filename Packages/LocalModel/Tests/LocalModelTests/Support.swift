import Foundation
import LocalModel
import Network
import Synchronization

@testable import LocalModelLive

/// Stands in for the program: a real process that names a port, behind which the test answers.
final class StubServer: Sendable {
    struct Request: Sendable {
        let path: String
        let headers: String
        let body: String
    }

    private let listener: NWListener
    private let seen = Mutex<[Request]>([])
    private let reply: @Sendable (Request) -> String?

    var requests: [Request] { seen.withLock { $0 } }
    var questions: [Request] { requests.filter { $0.path == "/completion" } }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// Without a reply the request stays open.
    init(reply: @escaping @Sendable (Request) -> String? = { _ in StubServer.answer("click 001") }) async throws {
        self.reply = reply
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.receive(connection, Data())
        }
        let isReady = Mutex(false)
        listener.stateUpdateHandler = { if $0 == .ready { isReady.withLock { $0 = true } } }
        listener.start(queue: .global())
        try await eventually { isReady.withLock { $0 } }
    }

    deinit { listener.cancel() }

    static func answer(_ text: String, logprob: Double = 0) -> String {
        #"{"content":"\#(text)","completion_probabilities":[{"logprob":\#(logprob)}]}"#
    }

    private func receive(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isDone, error in
            guard let self, error == nil else { return connection.cancel() }
            let all = before + (data ?? Data())
            let text = String(decoding: all, as: UTF8.self)
            guard let end = text.range(of: "\r\n\r\n") else {
                return isDone ? connection.cancel() : receive(connection, all)
            }
            let head = text[..<end.lowerBound]
            let body = String(text[end.upperBound...])
            let length = head.firstMatch(of: /(?i)content-length: (\d+)/).flatMap { Int($0.1) } ?? 0
            guard body.utf8.count >= length else { return receive(connection, all) }
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let request = Request(path: path, headers: String(head), body: body)
            seen.withLock { $0.append(request) }
            guard let reply = path == "/health" ? "{}" : reply(request) else { return }
            let response =
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(reply.utf8.count)\r\n"
                + "Connection: close\r\n\r\n" + reply
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    /// `/bin/sh` because macOS examines every new program first, which takes long. Its number goes into the file.
    func process(noting file: URL? = nil) throws -> LocalServer {
        let note = file.map { "echo $$ > '\($0.path(percentEncoded: false))'; " } ?? ""
        return try LocalServer(
            URL(filePath: "/bin/sh"),
            arguments: ["-c", note + "echo \"listening on http://127.0.0.1:\(port)\"; exec sleep 600"])
    }
}

struct TookTooLong: Error {}

func eventually(_ condition: () async -> Bool) async throws {
    let giveUp = ContinuousClock.now + .seconds(30)
    while await !condition() {
        guard .now < giveUp else { throw TookTooLong() }
        try await Task.sleep(for: .milliseconds(5))
    }
}

func isRunning(_ process: pid_t) -> Bool { kill(process, 0) == 0 }

/// A folder in which both downloads seem to be complete. The files take no room.
func completeFiles() throws -> LocalModelFiles {
    let files = LocalModelFiles(folder: .temporaryDirectory.appending(path: "local-model-\(UUID().uuidString)"))
    for package in [LocalModelFiles.model, LocalModelFiles.runtime] {
        let folder = files.store.location(of: package)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: package.files[0].path)
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(package.files[0].size))
        try handle.close()
    }
    return files
}
