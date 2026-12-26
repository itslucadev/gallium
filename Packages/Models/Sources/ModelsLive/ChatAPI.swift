import Core
import Foundation
import Models

/// A model behind OpenRouter or any other OpenAI-compatible address, also a local server without a key.
public final class ChatAPI: ModelAPI {
    private let provider: ModelProvider
    private let address: APIAddress
    private let model: String?
    private let key: @Sendable (APIOrigin) throws -> BoundKey?
    private let isOnline: @Sendable () async -> Bool
    private let session: URLSession

    /// What a key for this API has to be bound to.
    public var origin: APIOrigin { address.origin }
    public var billing: Billing { address.isLocal ? .free : .metered }
    private var isOpenRouter: Bool { provider.id == ModelProvider.openRouter.id }

    /// `key` is asked for every request, so a new key counts at once. A key for another origin is never sent.
    public static func openRouter(model: String? = nil, key: @escaping @Sendable (APIOrigin) throws -> BoundKey?)
        -> ChatAPI
    {
        ChatAPI(.openRouter, address: .openRouter, model: model, key: key)
    }

    /// `key` may return nil for a server that needs none.
    public static func custom(
        _ address: APIAddress, model: String?, key: @escaping @Sendable (APIOrigin) throws -> BoundKey?
    ) -> ChatAPI {
        ChatAPI(.custom, address: address, model: model, key: key)
    }

    init(
        _ provider: ModelProvider, address: APIAddress, model: String?,
        key: @escaping @Sendable (APIOrigin) throws -> BoundKey?,
        isOnline: @escaping @Sendable () async -> Bool = Connectivity.isOnline, silence: TimeInterval = 60
    ) {
        self.provider = provider
        self.address = address
        self.model = model ?? provider.defaultModel
        self.key = key
        self.isOnline = isOnline
        // Nothing is kept on disk: no cache, no cookies, no stored credentials.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = silence
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func check() async throws {
        let answer = try await get(isOpenRouter ? "key" : "models")
        // A valid key whose own limit is used up would fail on the first request.
        if isOpenRouter, let rest = answer["data"]?["limit_remaining"]?.decimal, rest <= 0 {
            throw Problem.usageLimit(service: provider.name)
        }
    }

    /// The models to choose from. On OpenRouter only those that can see and use tools.
    public func models() async throws -> [String] {
        let models = try await get("models")["data"]?.items ?? []
        return models.filter { model in
            guard isOpenRouter else { return true }
            let inputs = model["architecture"]?["input_modalities"]?.items ?? []
            return inputs.contains(.string("image"))
                && model["supported_parameters"]?.items?.contains(.string("tools")) == true
        }.compactMap { $0["id"]?.text }.sorted()
    }

    public func reply(to turn: Turn, tools: [ToolDefinition]) -> AsyncThrowingStream<ModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.stream(turn, tools) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    let problem = await self.explain(error)
                    // Whoever cancelled needs no explanation.
                    if Task.isCancelled { continuation.finish() } else { continuation.finish(throwing: problem) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func stream(_ turn: Turn, _ tools: [ToolDefinition], emit: (ModelEvent) -> Void) async throws {
        guard let model = turn.model ?? model, !model.isEmpty else {
            throw Problem.unexpected(detail: "no model chosen")
        }
        var request = try request("chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = ChatRequest(model: model, turn: turn, tools: tools, isOpenRouter: isOpenRouter).body.encoded

        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            for try await byte in bytes.prefix(16 * 1024) { body.append(byte) }
            throw problem(status, body)
        }
        var reply = ChatReply(service: provider.name)
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { break }
            guard let event = JSONValue(Data(data.utf8)) else { throw Problem.unavailable(service: provider.name) }
            if let event = try reply.take(event) { emit(event) }
        }
        try Task.checkCancellation()
        if let usage = reply.finalUsage { emit(.usage(usage)) }
        for request in try reply.finish() { emit(.toolRequest(request)) }
    }

    private func get(_ path: String) async throws -> JSONValue {
        do {
            let (data, response) = try await session.data(for: try request(path))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw problem(status, data) }
            guard let answer = JSONValue(data) else { throw Problem.unavailable(service: provider.name) }
            return answer
        } catch {
            throw await explain(error)
        }
    }

    private func request(_ path: String) throws -> URLRequest {
        var request = URLRequest(url: address.url.appending(path: path))
        let bound: BoundKey?
        do {
            bound = try key(address.origin)
        } catch {
            throw Problem.unexpected(detail: "key not readable")
        }
        let key = bound?.reveal(for: address.origin)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // The address was changed after the key was entered, so the user has to enter one for the new address.
        if bound != nil, key == nil { throw Problem.notSignedIn(service: provider.name) }
        if let key, !key.isEmpty {
            // A line break would add a header of its own.
            guard key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else {
                throw Problem.invalidKey(service: provider.name)
            }
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else if isOpenRouter {
            throw Problem.notSignedIn(service: provider.name)
        }
        return request
    }

    private func problem(_ status: Int, _ body: Data) -> Problem {
        let problem = Problem(service: provider.name, status: status, text: String(decoding: body, as: UTF8.self))
        // Without a key there is none to correct.
        let hasKey = ((try? key(address.origin)) ?? nil)?.reveal(for: address.origin)?.isEmpty == false
        return hasKey ? problem : problem.forSignIn
    }

    private func explain(_ error: any Error) async -> Problem {
        if let problem = error as? Problem { return problem }
        if let error = error as? URLError {
            if [.notConnectedToInternet, .dataNotAllowed].contains(error.code) { return .offline }
            if !address.isLocal, !(await isOnline()) { return .offline }
        }
        return .unavailable(service: provider.name)
    }
}

/// Key and screen content go to the chosen address only.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
