import Foundation
import Synchronization

/// Sends one HTTP request. Tests answer it themselves.
protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (body: Data, status: Int)

    /// Another one that shares no connection with this one.
    func fresh() -> any Transport
}

/// Keeps nothing on disk and follows no redirects, so that key and content go to one address only.
final class HTTPTransport: NSObject, Transport, URLSessionTaskDelegate {
    private let session: URLSession

    override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    /// A request on its way holds on to its transport, so nothing is cut off here.
    deinit { session.finishTasksAndInvalidate() }

    func fresh() -> any Transport { HTTPTransport() }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        let (data, response) = try await session.data(for: request, delegate: self)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// Talks to the decision model: asks twice when it is slow, and gives up in time.
final class JevClient: Sendable {
    /// How a question ended without an answer.
    enum Failure: Error, Equatable {
        case tooSlow, offline, failed, malformed, rejectedKey, usedUp

        /// Asking again with the same key is pointless.
        var isFinal: Bool { self == .rejectedKey || self == .usedUp }
    }

    struct Outcome: Sendable {
        let result: Result<Reply, Failure>
        let attempts: Int
    }

    private enum Event: Sendable {
        case ended(Result<Reply, Failure>)
        case isSlow
        case timeIsUp
    }

    private static let address = URL(string: "https://openrouter.ai/api/v1/")!

    /// The one over which something came back last. After sleep or a change of network a connection can be dead without
    /// a word: everything sent over it is lost.
    private let kept: Mutex<any Transport>
    private let isOpening = Mutex(false)
    private let rules: DecisionRules

    init(transport: any Transport, rules: DecisionRules) {
        kept = Mutex(transport)
        self.rules = rules
    }

    /// Opens the connection without asking anything.
    func connect(key: String) async -> Bool {
        await connect(key: key, over: kept.withLock { $0 })
    }

    private func connect(key: String, over transport: any Transport) async -> Bool {
        (try? await send(request("key", key: key), over: transport))?.status == 200
    }

    /// One at a time, so that nothing piles up while the service is silent.
    private func open(_ transport: any Transport, key: String) async {
        let isFree = isOpening.withLock { isOpening in
            defer { isOpening = true }
            return !isOpening
        }
        guard isFree else { return }
        _ = await connect(key: key, over: transport)
        isOpening.withLock { $0 = false }
    }

    func ask(_ body: Data, key: String) async -> Outcome {
        var request = request("systemone", key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return await firstReply(to: request, key: key)
    }

    private func firstReply(to request: URLRequest, key: String) async -> Outcome {
        let first = kept.withLock { $0 }
        return await withTaskGroup(of: Event.self) { [rules] group in
            defer { group.cancelAll() }
            group.addTask { .ended(await self.reply(to: request, over: first)) }
            group.addTask { await self.pause(rules.repeatAfter, then: .isSlow) }
            group.addTask { await self.pause(rules.giveUpAfter, then: .timeIsUp) }

            var second: (any Transport)?
            var attempts = 1
            var running = 1
            for await event in group {
                switch event {
                case .isSlow:
                    guard !Task.isCancelled else { continue }
                    let fresh = first.fresh()
                    second = fresh
                    group.addTask { .ended(await self.reply(to: request, over: fresh)) }
                    attempts += 1
                    running += 1
                case .timeIsUp:
                    // On a slow network a new connection takes longer than a question may. The next one finds it open.
                    if let second, !Task.isCancelled { Task { await self.open(second, key: key) } }
                    return Outcome(result: .failure(.tooSlow), attempts: attempts)
                case .ended(let result):
                    running -= 1
                    // A failure counts only if no other attempt can still answer.
                    if case .failure(let failure) = result, running > 0, !failure.isFinal { continue }
                    return Outcome(result: result, attempts: attempts)
                }
            }
            return Outcome(result: .failure(.failed), attempts: attempts)
        }
    }

    private func pause(_ duration: Duration, then event: Event) async -> Event {
        try? await Task.sleep(for: duration)
        return event
    }

    private func send(
        _ request: URLRequest, over transport: any Transport
    ) async throws -> (body: Data, status: Int) {
        let answer = try await transport.send(request)
        kept.withLock { $0 = transport }
        return answer
    }

    private func reply(to request: URLRequest, over transport: any Transport) async -> Result<Reply, Failure> {
        do {
            let (body, status) = try await send(request, over: transport)
            switch status {
            case 200: return .success(try Reply(body, model: rules.model))
            case 401: return .failure(.rejectedKey)
            case 402, 403: return .failure(.usedUp)
            default: return .failure(.failed)
            }
        } catch is MalformedReply {
            return .failure(.malformed)
        } catch let error as URLError where [.notConnectedToInternet, .dataNotAllowed].contains(error.code) {
            return .failure(.offline)
        } catch {
            return .failure(.failed)
        }
    }

    private func request(_ path: String, key: String) -> URLRequest {
        var request = URLRequest(url: Self.address.appending(path: path))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }
}
