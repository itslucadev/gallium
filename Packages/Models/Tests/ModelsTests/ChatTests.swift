import Core
import Foundation
import Models
import Network
import Synchronization
import Testing

@testable import ModelsLive

/// A small HTTP server on this Mac that plays an OpenAI-compatible service.
private final class ChatServer: Sendable {
    struct Request: Sendable {
        let head: HTTPHead
        let body: JSONValue
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "chat-server")
    private let received = Mutex<[Request]>([])
    private let answer: @Sendable (HTTPHead) -> String?

    var requests: [Request] { received.withLock { $0 } }
    var address: APIAddress {
        get throws { try APIAddress("http://127.0.0.1:\(listener.port?.rawValue ?? 0)/v1") }
    }

    /// `answer` returns the whole response; nil keeps the connection open without one.
    init(_ answer: @escaping @Sendable (HTTPHead) -> String?) async throws {
        self.answer = answer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let (states, sink) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { sink.yield($0) }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            read(connection, Data())
        }
        listener.start(queue: queue)
        for await state in states { if case .ready = state { break } }
    }

    deinit { listener.cancel() }

    private func read(_ connection: NWConnection, _ earlier: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] data, _, isDone, _ in
            let buffer = earlier + (data ?? Data())
            var rest = buffer
            if let head = try? HTTPHead.take(from: &rest), rest.count >= head.bodySize {
                received.withLock { $0.append(Request(head: head, body: JSONValue(rest) ?? .null)) }
                guard let text = answer(head) else { return }
                connection.send(
                    content: Data(text.utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if !isDone {
                read(connection, buffer)
            }
        }
    }
}

private func response(_ status: Int, _ body: String, headers: String = "") -> String {
    "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\n\(headers)Content-Length: \(body.utf8.count)\r\n"
        + "Connection: close\r\n\r\n\(body)"
}

private func stream(_ events: String...) -> String {
    let body = events.map { "data: \($0)\n\n" }.joined()
    return response(200, ": PROCESSING\n\n" + body)
}

private func delta(_ text: String) -> String { #"{"choices":[{"delta":{"content":"\#(text)"}}]}"# }
private func ending(_ reason: String) -> String { #"{"choices":[{"delta":{},"finish_reason":"\#(reason)"}]}"# }
private func call(_ index: Int, id: String = "", name: String = "", _ arguments: String) -> String {
    let arguments = JSONValue.string(arguments).encodedText
    return
        #"{"choices":[{"delta":{"tool_calls":[{"index":\#(index),"id":"\#(id)","function":{"name":"\#(name)","arguments":\#(arguments)}}]}}]}"#
}

private let usage = #"{"choices":[],"usage":{"prompt_tokens":100,"completion_tokens":7,"cost":0.000123}}"#

private func api(
    _ server: ChatServer, _ provider: ModelProvider = .custom, key: String? = "test-key", silence: TimeInterval = 5
) throws -> ChatAPI {
    ChatAPI(
        provider, address: try server.address, model: "test-model",
        key: { origin in key.map { BoundKey($0, for: origin) } },
        isOnline: { true }, silence: silence)
}

private func collect(_ stream: AsyncThrowingStream<ModelEvent, any Error>) async throws -> [ModelEvent] {
    var events: [ModelEvent] = []
    for try await event in stream { events.append(event) }
    return events
}

@Test func theAPIStreamsTextAndCompleteToolRequests() async throws {
    let server = try await ChatServer { _ in
        stream(
            delta("Op"), delta("ening."), call(0, id: "a", name: "open_app", #"{"app":"#), call(0, #""Notes"}"#),
            call(1, id: "b", name: "look", ""), ending("tool_calls"), usage, "[DONE]")
    }
    let events = try await collect(try api(server).reply(to: turn("Open Notes"), tools: ToolDefinition.all))
    #expect(
        events == [
            .text("Op"), .text("ening."),
            .usage(Usage(inputTokens: 100, outputTokens: 7, costInUSD: Decimal(string: "0.000123"))),
            .toolRequest(ToolRequest(id: "a", name: "open_app", arguments: #"{"app":"Notes"}"#)),
            .toolRequest(ToolRequest(id: "b", name: "look", arguments: "")),
        ])
    let request = try #require(server.requests.first)
    #expect(request.head.path == "/v1/chat/completions")
    #expect(request.head.headers["authorization"] == "Bearer test-key")
    #expect(request.body["model"] == .string("test-model"))
    #expect(request.body["tools"]?.items?.count == ToolDefinition.all.count)
}

@Test func unfinishedToolRequestsAreNeverPassedOn() async throws {
    let whole = call(0, id: "a", name: "look", "{}")
    let cut = call(1, id: "b", name: "type", #"{"text":"rm"#)
    let replies = [
        stream(whole, cut, ending("length"), "[DONE]"), stream(whole, cut, ending("tool_calls"), "[DONE]"),
        stream(whole, cut, ending("content_filter"), "[DONE]"), stream(whole), stream(whole, "[DONE]"),
        stream(whole, #"{"choices":["#), stream(whole, #"{"error":{"code":502,"message":"lost"}}"#),
        stream(call(0, name: "look", "{}"), ending("tool_calls")),
        stream(call(0, id: "a", name: "look", "[1]"), ending("tool_calls")),
    ]
    for reply in replies {
        let server = try await ChatServer { _ in reply }
        var received: [ModelEvent] = []
        var failure: Problem?
        do {
            for try await event in try api(server).reply(to: turn("x"), tools: ToolDefinition.all) {
                received.append(event)
            }
        } catch { failure = error as? Problem }
        #expect(failure != nil, "\(reply)")
        #expect(received.isEmpty, "\(reply)")
    }
}

@Test func apiFailuresAreNamed() async throws {
    let cases: [(Int, String, Problem)] = [
        (401, "{}", .invalidKey(service: "API")), (403, "{}", .invalidKey(service: "API")),
        (403, #"{"error":{"message":"Key limit exceeded"}}"#, .usageLimit(service: "API")),
        (402, "{}", .usageLimit(service: "API")), (429, "{}", .usageLimit(service: "API")),
        (500, "{}", .unavailable(service: "API")), (404, "{}", .unexpected(detail: "API: HTTP 404")),
    ]
    for (status, body, expected) in cases {
        let server = try await ChatServer { _ in response(status, body) }
        #expect(await problem(try api(server).reply(to: turn("x"), tools: [])) == expected)
        await #expect(throws: expected) { try await api(server).check() }
    }
}

@Test func aKeyIsCheckedWithoutAConversation() async throws {
    let server = try await ChatServer { head in
        head.headers["authorization"] == "Bearer test-key"
            ? response(200, #"{"data":[{"id":"b"},{"id":"a"}]}"#) : response(401, "{}")
    }
    try await api(server).check()
    #expect(try await api(server).models() == ["a", "b"])
    await #expect(throws: Problem.invalidKey(service: "API")) { try await api(server, key: "wrong").check() }
    await #expect(throws: Problem.notSignedIn(service: "API")) { try await api(server, key: nil).check() }
    await #expect(throws: Problem.invalidKey(service: "API")) { try await api(server, key: "a\r\nX: b").check() }
    #expect(server.requests.allSatisfy { $0.head.method == "GET" })
    await #expect(throws: Problem.notSignedIn(service: "OpenRouter")) {
        try await api(server, .openRouter, key: nil).check()
    }

    let used = try await ChatServer { _ in response(200, #"{"data":{"limit_remaining":0}}"#) }
    await #expect(throws: Problem.usageLimit(service: "OpenRouter")) { try await api(used, .openRouter).check() }
}

@Test func aKeyIsSentOnlyToItsOwnOrigin() async throws {
    let first = try await ChatServer { _ in response(200, #"{"data":[]}"#) }
    let second = try await ChatServer { _ in response(200, #"{"data":[]}"#) }
    // What the Keychain holds after the user entered a key for the first server.
    let stored = BoundKey("test-key", for: try first.address.origin).stored
    let models = LiveModels { _, _ in BoundKey(stored: stored) }
    func choice(_ server: ChatServer) throws -> ModelChoice {
        ModelChoice(provider: ModelProvider.custom.id, model: "m", address: try server.address.url)
    }
    try await models.api(for: choice(first)).check()
    #expect(first.requests.first?.head.headers["authorization"] == "Bearer test-key")

    let changed = try models.api(for: choice(second))
    await #expect(throws: Problem.notSignedIn(service: "API")) { try await changed.check() }
    #expect(await problem(changed.reply(to: turn("x"), tools: [])) == .notSignedIn(service: "API"))
    #expect(second.requests.isEmpty)

    try await models.api(for: choice(second), newKey: "new-key").check()
    #expect(second.requests.map { $0.head.headers["authorization"] } == ["Bearer new-key"])
}

@Test func originsAreComparedExactly() throws {
    func origin(_ text: String) throws -> APIOrigin { try APIAddress(text).origin }
    let key = BoundKey("test-key", for: try origin("https://api.example.com/v1"))
    for same in ["https://API.example.com:443/v2", "api.example.com"] {
        #expect(key.reveal(for: try origin(same)) == "test-key")
    }
    for other in ["https://api.example.com:8443/v1", "https://example.com/v1", "https://api.example.com.evil.test/v1"] {
        #expect(key.reveal(for: try origin(other)) == nil)
    }
    #expect(try origin("http://localhost/v1") != origin("https://localhost/v1"))
    #expect(BoundKey(stored: key.stored) == key)
    #expect(BoundKey(stored: "test-key") == nil)
    #expect(!"\(key) \(String(reflecting: key))".contains("test-key"))
}

@Test func aLocalServerNeedsNoKey() async throws {
    let server = try await ChatServer { _ in stream(delta("Hi"), ending("stop"), "[DONE]") }
    let local = try api(server, key: nil)
    #expect(local.billing == .free)
    #expect(try await collect(local.reply(to: turn("x"), tools: [])) == [.text("Hi")])
    #expect(server.requests.first?.head.headers["authorization"] == nil)
}

@Test func nothingFollowsARedirect() async throws {
    let target = try await ChatServer { _ in response(200, "{}") }
    let place = try target.address.url.absoluteString
    let server = try await ChatServer { _ in response(307, "", headers: "Location: \(place)\r\n") }
    await #expect(throws: Problem.self) { try await api(server).check() }
    #expect(await problem(try api(server).reply(to: turn("x"), tools: [])) != nil)
    #expect(target.requests.isEmpty)
}

@Test func aSilentOrMissingServerIsUnavailable() async throws {
    let server = try await ChatServer { _ in nil }
    let silent = try api(server, silence: 0.5)
    #expect(await problem(silent.reply(to: turn("x"), tools: [])) == .unavailable(service: "API"))
    let nobody = ChatAPI(.custom, address: try APIAddress("http://127.0.0.1:1/v1"), model: "m", key: { _ in nil })
    #expect(await problem(nobody.reply(to: turn("x"), tools: [])) == .unavailable(service: "API"))
    let far = ChatAPI(
        .custom, address: try APIAddress("https://127.0.0.2:1/v1"), model: "m", key: { _ in nil }, isOnline: { false },
        silence: 0.5)
    #expect(await problem(far.reply(to: turn("x"), tools: [])) == .offline)
}

@Test func theConversationIsSentInTheFormOfTheService() throws {
    let request = ToolRequest(id: "a", name: "look", arguments: "")
    let look = ToolResult(.done, screen: screen)
    let messages =
        [Message(.user, [.text("Look"), .image(pixel)])]
        + (0..<3).flatMap { _ in
            [Message(.assistant, [.toolRequest(request)]), Message(.user, [.toolResult(id: "a", look)])]
        }
    let conversation = Turn(conversation: UUID(), instructions: "Be brief.", messages: messages)
    func sent(_ isOpenRouter: Bool) throws -> [JSONValue] {
        let body = ChatRequest(model: "m", turn: conversation, tools: [], isOpenRouter: isOpenRouter).body
        return try #require(body["messages"]?.items)
    }
    let openRouter = try sent(true)
    #expect(
        openRouter.map { $0["role"]?.text } == [
            "system", "user", "assistant", "tool", "assistant", "tool", "assistant", "tool",
        ])
    #expect(openRouter[2]["tool_calls"]?.items?.first?["function"]?["arguments"] == .string("{}"))
    #expect(openRouter[3]["content"]?.items?.last?["type"] == .string("image_url"))

    // Pictures in a tool result are an extension that most services refuse.
    let others = try sent(false)
    #expect(others.map { $0["role"]?.text }.suffix(3) == ["assistant", "tool", "user"])
    #expect(others.last?["content"]?.items?.last?["type"] == .string("image_url"))
    for messages in [openRouter, others] {
        let text = JSONValue.array(messages).encodedText
        #expect(text.components(separatedBy: "data:image/png").count - 1 == ChatRequest.imageLimit)
        #expect(text.contains("older screenshot left out"))
    }
}

@Test func addressesAreUnderstoodOrRefused() throws {
    let good = [
        "https://api.example.com/v1": "https://api.example.com/v1",
        " https://api.example.com/v1/chat/completions ": "https://api.example.com/v1",
        "api.example.com/v1/": "https://api.example.com/v1", "localhost:11434/v1": "http://localhost:11434/v1",
        "http://127.0.0.1:1234/v1/models": "http://127.0.0.1:1234/v1", "http://[::1]:80/v1": "http://[::1]:80/v1",
    ]
    for (text, expected) in good { #expect(try APIAddress(text).url.absoluteString == expected) }
    for text in ["http://api.example.com/v1", "http://localhost.example.com", "http://192.168.1.2/v1"] {
        #expect(throws: AddressProblem.insecure) { try APIAddress(text) }
    }
    for text in ["", "ftp://a", "https://", "https://user:key@a.com", "https://a.com?key=1", "file:///etc"] {
        #expect(throws: AddressProblem.invalid, "\(text)") { try APIAddress(text) }
    }
}
