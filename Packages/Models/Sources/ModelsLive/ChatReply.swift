import Core
import Foundation
import Models

/// Puts a streamed chat completion together. Tool requests come out only when the reply is complete and all of them
/// are well formed.
struct ChatReply {
    private struct Call {
        var id = ""
        var name = ""
        var arguments = ""
    }

    let service: String
    private var calls: [Int: Call] = [:]
    private var ending: String?
    private var usage: Usage?

    init(service: String) {
        self.service = service
    }

    /// Takes one event of the stream.
    mutating func take(_ event: JSONValue) throws -> ModelEvent? {
        if let error = event["error"] {
            throw Problem(service: service, status: error["code"]?.integer, text: error.encodedText)
        }
        if let used = event["usage"] {
            usage = Usage(
                inputTokens: used["prompt_tokens"]?.integer ?? 0, outputTokens: used["completion_tokens"]?.integer ?? 0,
                costInUSD: used["cost"]?.decimal)
        }
        guard let choice = event["choices"]?.items?.first else { return nil }
        ending = choice["finish_reason"]?.text ?? ending
        for (position, part) in (choice["delta"]?["tool_calls"]?.items ?? []).enumerated() {
            let index = part["index"]?.integer ?? position
            var call = calls[index] ?? Call()
            if let id = part["id"]?.text, !id.isEmpty { call.id = id }
            if let name = part["function"]?["name"]?.text, !name.isEmpty { call.name = name }
            call.arguments += part["function"]?["arguments"]?.text ?? ""
            calls[index] = call
        }
        guard let text = choice["delta"]?["content"]?.text, !text.isEmpty else { return nil }
        return .text(text)
    }

    /// Call at the end of the stream. `finish` still reports the usage when the reply turns out to be unusable.
    var finalUsage: Usage? { usage }

    func finish() throws -> [ToolRequest] {
        guard let ending else { throw Problem.unavailable(service: service) }
        guard !calls.isEmpty else {
            if ending == "error" { throw Problem.unavailable(service: service) }
            return []
        }
        guard ["tool_calls", "stop", "function_call"].contains(ending) else {
            throw Problem.unexpected(detail: "\(service): tool request cut off")
        }
        return try calls.sorted { $0.key < $1.key }.map { _, call in
            let isObject = call.arguments.isEmpty || JSONValue(Data(call.arguments.utf8))?.fields != nil
            guard !call.id.isEmpty, !call.name.isEmpty, isObject else {
                throw Problem.unexpected(detail: "\(service): malformed tool request")
            }
            return ToolRequest(id: call.id, name: call.name, arguments: call.arguments)
        }
    }
}
