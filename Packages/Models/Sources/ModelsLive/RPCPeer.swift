import Core
import Foundation
import Synchronization

/// The agent answered a request with an error.
struct RPCError: Error {
    let code: Int
    /// May hold user content: only searched for known causes, never logged.
    let text: String
}

/// The agent ended or was ended before it was finished.
struct AgentEnded: Error {}

/// JSON-RPC over the agent's standard input and output, in both directions.
final class RPCPeer: Sendable {
    enum Message: Sendable {
        case note(method: String, JSONValue)
        /// The answer to a request sent with `post`.
        case answer(id: Int, Result<JSONValue, RPCError>)
        /// The agent tried something that is not Gallium's.
        case violation(String)
    }

    enum Reply: Sendable {
        case result(JSONValue)
        case refused
    }

    private struct State {
        var nextID = 1
        var pending: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
        var hasEnded = false
    }

    /// In the order the agent sent them; ends with the agent.
    let messages: AsyncStream<Message>

    private let sink: AsyncStream<Message>.Continuation
    private let process: AgentProcess
    private let state = Mutex(State())

    init(_ process: AgentProcess) {
        self.process = process
        (messages, sink) = AsyncStream.makeStream()
    }

    /// Starts reading. `onRequest` answers what the agent asks; requests may overlap.
    func start(onRequest: @escaping @Sendable (_ method: String, JSONValue) async -> Reply) {
        Task { [self] in
            for await line in process.lines {
                guard let message = JSONValue(line) else { continue }
                if let method = message["method"]?.text {
                    let parameters = message["params"] ?? .object([:])
                    if let id = message["id"] {
                        Task { [self] in answer(id, await onRequest(method, parameters)) }
                    } else {
                        sink.yield(.note(method: method, parameters))
                    }
                } else if let id = message["id"]?.integer {
                    receive(id, message)
                }
            }
            end()
        }
    }

    func reportViolation(_ detail: String) { sink.yield(.violation(detail)) }

    func notify(_ method: String) {
        send(["method": .string(method), "params": .object([:])])
    }

    /// Waits for the answer. Ends early only when the agent ends, so whoever cancels has to end the agent.
    func call(_ method: String, _ parameters: [String: JSONValue]) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { continuation in
            let id = state.withLock { state -> Int? in
                guard !state.hasEnded else { return nil }
                defer { state.nextID += 1 }
                state.pending[state.nextID] = continuation
                return state.nextID
            }
            guard let id else { return continuation.resume(throwing: AgentEnded()) }
            send(["id": .number(Double(id)), "method": .string(method), "params": .object(parameters)])
        }
    }

    /// Sends a request whose answer arrives in `messages`, in order with everything before it.
    func post(_ method: String, _ parameters: [String: JSONValue]) -> Int {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        send(["id": .number(Double(id)), "method": .string(method), "params": .object(parameters)])
        return id
    }

    private func receive(_ id: Int, _ message: JSONValue) {
        let result: Result<JSONValue, RPCError>
        if let error = message["error"] {
            result = .failure(RPCError(code: error["code"]?.integer ?? 0, text: error.encodedText))
        } else {
            result = .success(message["result"] ?? .null)
        }
        if let continuation = state.withLock({ $0.pending.removeValue(forKey: id) }) {
            continuation.resume(with: result.mapError { $0 })
        } else {
            sink.yield(.answer(id: id, result))
        }
    }

    private func answer(_ id: JSONValue, _ reply: Reply) {
        switch reply {
        case .result(let result): send(["id": id, "result": result])
        case .refused:
            send(["id": id, "error": .object(["code": .number(-32601), "message": .string("refused")])])
        }
    }

    private func send(_ message: [String: JSONValue]) {
        process.send(JSONValue.object(message.merging(["jsonrpc": .string("2.0")]) { $1 }).encoded)
    }

    private func end() {
        let pending = state.withLock { state in
            state.hasEnded = true
            defer { state.pending = [:] }
            return state.pending.values
        }
        for continuation in pending { continuation.resume(throwing: AgentEnded()) }
        sink.finish()
    }
}
