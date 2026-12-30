import Core
import Darwin
import Foundation
import Network
import Security

/// The secret of one agent session. Prints as `<secret>`, so that it cannot slip into a log.
struct SessionSecret: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let bytes: [UInt8]

    init() throws {
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
            throw Problem.unexpected(detail: "no random numbers")
        }
        bytes = Array(random.map { String(format: "%02x", $0) }.joined().utf8)
    }

    /// Only for the agent it belongs to.
    func reveal() -> String { String(decoding: bytes, as: UTF8.self) }

    /// Takes the same time wherever the first difference is.
    func matches(authorization: String?) -> Bool {
        let given = Array((authorization ?? "").utf8)
        let expected = Array("Bearer ".utf8) + bytes
        return given.count == expected.count && timingsafe_bcmp(given, expected, expected.count) == 0
    }

    var description: String { "<secret>" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// Offers Gallium's tools to one agent session over MCP (streamable HTTP with JSON answers). It listens on 127.0.0.1
/// only, on a random port, and answers nobody without the session's secret.
actor MCPServer {
    struct Limits: Sendable {
        var bodySize = 1 << 20
        var connections = 16
        /// To send a complete request, and to prove the secret after connecting.
        var requestTime = Duration.seconds(10)
    }

    private struct Answer {
        var status: Int
        var body: JSONValue?
    }

    private static let versions = ["2025-03-26", "2025-06-18", "2025-11-25"]
    static let name = "gallium"

    nonisolated let secret: SessionSecret
    private let queue = DispatchSerialQueue(label: "app.getgallium.mcp")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let desk: ToolDesk
    private let limits: Limits
    private let listener: NWListener
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var isStopped = false
    private(set) var port: UInt16 = 0

    init(desk: ToolDesk, limits: Limits = Limits()) throws {
        secret = try SessionSecret()
        self.desk = desk
        self.limits = limits
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.acceptLocalOnly = true
        listener = try NWListener(using: parameters)
    }

    var address: String { "http://127.0.0.1:\(port)/mcp" }

    func start() async throws {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            self.assumeIsolated { $0.accept(connection) }
        }
        let (states, sink) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { sink.yield($0) }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                guard let port = listener.port?.rawValue, port != 0 else { break }
                self.port = port
                return
            case .failed, .cancelled: throw Problem.unexpected(detail: "tool server did not start")
            default: break
            }
        }
        throw Problem.unexpected(detail: "tool server did not start")
    }

    /// Returns when the port is closed.
    func stop() async {
        guard !isStopped else { return }
        isStopped = true
        for connection in connections.values { connection.cancel() }
        connections = [:]
        await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { if case .cancelled = $0 { continuation.resume() } }
            listener.cancel()
        }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard connections.count < limits.connections else { return connection.cancel() }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.start(queue: queue)
        Task {
            await serve(connection)
            connection.cancel()
            connections[id] = nil
        }
    }

    private func serve(_ connection: NWConnection) async {
        var buffer = Data()
        var isKnown = false
        while true {
            do {
                // A known agent may keep its connection open between requests; everybody else is on the clock.
                if isKnown, buffer.isEmpty {
                    guard let data = await connection.receive() else { return }
                    buffer = data
                }
                let clock = Task { [limits] in
                    try await Task.sleep(for: limits.requestTime)
                    connection.cancel()
                }
                defer { clock.cancel() }

                var head = try HTTPHead.take(from: &buffer)
                while head == nil {
                    guard let data = await connection.receive() else { return }
                    buffer += data
                    head = try HTTPHead.take(from: &buffer)
                }
                guard let head else { return }
                // Before the body, so that nobody without the secret can make Gallium read one.
                try check(head)
                isKnown = true
                while buffer.count < head.bodySize {
                    guard let data = await connection.receive() else { return }
                    buffer += data
                }
                clock.cancel()
                let body = Data(buffer.prefix(head.bodySize))
                buffer = Data(buffer.dropFirst(head.bodySize))
                guard await connection.send(Self.encode(await answer(body))) else { return }
            } catch {
                _ = await connection.send(Self.encode(Answer(status: error.status), closing: true))
                return
            }
        }
    }

    private func check(_ head: HTTPHead) throws(HTTPHead.Refusal) {
        // A web page can neither know the port as host name nor leave out its origin.
        guard head.headers["host"] == "127.0.0.1:\(port)", head.headers["origin"] == nil else {
            throw HTTPHead.Refusal(status: 403)
        }
        guard secret.matches(authorization: head.headers["authorization"]) else {
            throw HTTPHead.Refusal(status: 401)
        }
        guard head.path == "/mcp" else { throw HTTPHead.Refusal(status: 404) }
        guard head.method == "POST" else { throw HTTPHead.Refusal(status: 405) }
        guard head.bodySize <= limits.bodySize else { throw HTTPHead.Refusal(status: 413) }
    }

    private static func encode(_ answer: Answer, closing: Bool = false) -> Data {
        let body = answer.body?.encoded ?? Data()
        var head = "HTTP/1.1 \(answer.status) \(HTTPURLResponse.localizedString(forStatusCode: answer.status))\r\n"
        head += "Content-Length: \(body.count)\r\nCache-Control: no-store\r\n"
        if answer.body != nil { head += "Content-Type: application/json\r\n" }
        if answer.status == 405 { head += "Allow: POST\r\n" }
        if closing { head += "Connection: close\r\n" }
        return Data((head + "\r\n").utf8) + body
    }

    // MARK: Protocol

    private func answer(_ body: Data) async -> Answer {
        guard let message = JSONValue(body), message.fields != nil, let method = message["method"]?.text else {
            return Answer(status: 400)
        }
        // A message without an id is a notification and gets no answer.
        guard let id = message["id"] else { return Answer(status: 202) }
        guard id.text != nil || id.integer != nil else { return Answer(status: 400) }

        let result: JSONValue
        switch method {
        case "initialize":
            let wanted = message["params"]?["protocolVersion"]?.text ?? ""
            result = .object([
                "protocolVersion": .string(Self.versions.contains(wanted) ? wanted : "2025-06-18"),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string(Self.name), "version": .string("1")]),
            ])
        case "ping": result = .object([:])
        case "tools/list":
            result = .object([
                "tools": .array(
                    ToolDefinition.all.map { tool in
                        .object([
                            "name": .string(tool.name), "description": .string(tool.description),
                            "inputSchema": tool.inputSchema,
                        ])
                    })
            ])
        case "tools/call":
            guard let name = message["params"]?["name"]?.text else {
                return failure(id, code: -32602, "name required")
            }
            let arguments = message["params"]?["arguments"] ?? .object([:])
            let request = ToolRequest(id: id.encodedText, name: name, arguments: arguments.encodedText)
            result = Self.content(ToolAnswer(await desk.run(request)))
        default: return failure(id, code: -32601, "not found")
        }
        return Answer(status: 200, body: .object(["jsonrpc": .string("2.0"), "id": id, "result": result]))
    }

    private func failure(_ id: JSONValue, code: Double, _ message: String) -> Answer {
        let error = JSONValue.object(["code": .number(code), "message": .string(message)])
        return Answer(status: 200, body: .object(["jsonrpc": .string("2.0"), "id": id, "error": error]))
    }

    private static func content(_ answer: ToolAnswer) -> JSONValue {
        var content = [JSONValue.text(answer.text)]
        if let image = answer.image {
            content.append(
                .object([
                    "type": .string("image"), "mimeType": .string(image.format.rawValue),
                    "data": .string(image.data.base64EncodedString()),
                ]))
        }
        return .object(["content": .array(content), "isError": .bool(answer.isError)])
    }
}

extension NWConnection {
    /// The next bytes; nil when the connection has ended.
    fileprivate func receive() async -> Data? {
        await withCheckedContinuation { continuation in
            receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                continuation.resume(returning: data.flatMap { $0.isEmpty ? nil : $0 })
            }
        }
    }

    fileprivate func send(_ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }
}
