import Foundation

/// Sends one HTTP request. Tests answer it themselves.
protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (body: Data, status: Int)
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

    deinit { session.finishTasksAndInvalidate() }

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
struct JevClient: Sendable {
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

    let transport: any Transport
    let rules: DecisionRules

    /// Opens the connection without asking anything.
    func connect(key: String) async -> Bool {
        (try? await transport.send(request("key", key: key)))?.status == 200
    }

    func ask(_ body: Data, key: String) async -> Outcome {
        var request = request("systemone", key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return await firstReply(to: request)
    }

    private func firstReply(to request: URLRequest) async -> Outcome {
        await withTaskGroup(of: Event.self) { group in
            defer { group.cancelAll() }
            group.addTask { .ended(await reply(to: request)) }
            group.addTask { await pause(rules.repeatAfter, then: .isSlow) }
            group.addTask { await pause(rules.giveUpAfter, then: .timeIsUp) }

            var attempts = 1
            var running = 1
            for await event in group {
                switch event {
                case .isSlow:
                    guard group.addTaskUnlessCancelled(operation: { .ended(await reply(to: request)) }) else {
                        continue
                    }
                    attempts += 1
                    running += 1
                case .timeIsUp:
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

    private func reply(to request: URLRequest) async -> Result<Reply, Failure> {
        do {
            let (body, status) = try await transport.send(request)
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
