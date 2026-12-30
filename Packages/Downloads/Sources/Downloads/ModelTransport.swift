import Core
import Foundation

struct ModelResponse: Sendable {
    /// False if the server sends the file from its beginning, whatever was asked for.
    let continuesAtOffset: Bool
    let chunks: AsyncThrowingStream<Data, any Error>
    /// For whoever has enough before the end: leaving the chunks alone does not stop the transfer.
    var cancel: @Sendable () -> Void = {}
}

/// The server answered with something else than the file.
struct HTTPStatus: Error {
    let code: Int
}

protocol ModelTransport: Sendable {
    /// Throws a `Problem` or an `HTTPStatus`.
    func open(_ url: URL, from offset: Int) async throws -> ModelResponse
}

/// Downloads over HTTPS. Sends nothing but the address of the file.
struct HTTPModelTransport: ModelTransport {
    /// The name of the service for a `Problem`.
    static func service(of url: URL?) -> String {
        url?.host()?.hasSuffix("huggingface.co") == true ? "Hugging Face" : "GitHub"
    }

    /// Both services keep their files on other servers. Nothing leads anywhere else, and never without encryption.
    static func mayRedirect(from: URL?, to: URL?) -> Bool {
        guard let from = from?.host(), let to, to.scheme == "https", let host = to.host() else { return false }
        let own = from == "huggingface.co" ? ["huggingface.co", "hf.co"] : ["github.com", "githubusercontent.com"]
        return own.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func open(_ url: URL, from offset: Int) async throws -> ModelResponse {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Gallium"]
        let receiver = Receiver()
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        let task = session.dataTask(with: request)
        receiver.chunksEnd = { task.cancel() }
        defer { session.finishTasksAndInvalidate() }
        let status = try await withTaskCancellationHandler {
            try await receiver.status { task.resume() }
        } onCancel: {
            task.cancel()
        }
        guard status == 200 || status == 206 else {
            task.cancel()
            throw HTTPStatus(code: status)
        }
        return ModelResponse(continuesAtOffset: status == 206, chunks: receiver.chunks) { task.cancel() }
    }

    static func problem(for error: any Error, at url: URL?) -> any Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed,
            .dataNotAllowed, .internationalRoamingOff:
            return Problem.offline
        default: return Problem.unavailable(service: service(of: url))
        }
    }
}

/// One answer: first its status, then its data. Its methods run one after the other on the queue of the session.
private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let chunks: AsyncThrowingStream<Data, any Error>
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let answer: AsyncThrowingStream<Int, any Error>
    private let answered: AsyncThrowingStream<Int, any Error>.Continuation

    /// Set once, before the task starts.
    var chunksEnd: @Sendable () -> Void = {} {
        didSet { continuation.onTermination = { [chunksEnd] _ in chunksEnd() } }
    }

    override init() {
        (chunks, continuation) = AsyncThrowingStream.makeStream()
        (answer, answered) = AsyncThrowingStream.makeStream()
    }

    func status(_ start: () -> Void) async throws -> Int {
        start()
        for try await status in answer { return status }
        throw CancellationError()
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        answered.yield((response as? HTTPURLResponse)?.statusCode ?? 0)
        answered.finish()
        return .allow
    }

    /// A redirect that is not followed is the answer, and no answer is a file.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        HTTPModelTransport.mayRedirect(from: task.originalRequest?.url, to: request.url) ? request : nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        continuation.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let error = error.map { HTTPModelTransport.problem(for: $0, at: task.originalRequest?.url) }
        answered.finish(throwing: error)
        continuation.finish(throwing: error)
    }
}
