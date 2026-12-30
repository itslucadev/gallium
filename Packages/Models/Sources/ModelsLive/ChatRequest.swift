import Core
import Foundation
import Models

/// Turns a conversation into the body of a chat completion.
struct ChatRequest {
    /// Older screenshots only cost time and money.
    static let imageLimit = 3

    let model: String
    let turn: Turn
    let tools: [ToolDefinition]
    /// OpenRouter takes pictures inside a tool result. Most others only take them from the user.
    let isOpenRouter: Bool

    var body: JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model), "messages": .array(messages), "stream": .bool(true),
            "stream_options": .object(["include_usage": .bool(true)]),
        ]
        if isOpenRouter {
            // Without a limit OpenRouter reserves credit for the longest possible answer.
            body["max_tokens"] = .number(4000)
            body["usage"] = .object(["include": .bool(true)])
        }
        if !tools.isEmpty {
            body["tools"] = .array(
                tools.map { tool in
                    .object([
                        "type": .string("function"),
                        "function": .object([
                            "name": .string(tool.name), "description": .string(tool.description),
                            "parameters": tool.inputSchema,
                        ]),
                    ])
                })
        }
        return .object(body)
    }

    private var messages: [JSONValue] {
        var images = ImageBudget(turn.messages, limit: Self.imageLimit)
        let system = JSONValue.object(["role": .string("system"), "content": .string(turn.instructions)])
        return (turn.instructions.isEmpty ? [] : [system])
            + turn.messages.flatMap { message in
                message.role == .user ? user(message, &images) : [assistant(message)]
            }
    }

    private func assistant(_ message: Message) -> JSONValue {
        var texts: [String] = []
        var calls: [JSONValue] = []
        for part in message.parts {
            switch part {
            case .text(let text): texts.append(text)
            case .toolRequest(let request):
                calls.append(
                    .object([
                        "id": .string(request.id), "type": .string("function"),
                        "function": .object([
                            "name": .string(request.name),
                            "arguments": .string(request.arguments.isEmpty ? "{}" : request.arguments),
                        ]),
                    ]))
            case .image, .toolResult: break
            }
        }
        var fields: [String: JSONValue] = ["role": .string("assistant")]
        fields["content"] = texts.isEmpty && !calls.isEmpty ? .null : .string(texts.joined(separator: "\n"))
        if !calls.isEmpty { fields["tool_calls"] = .array(calls) }
        return .object(fields)
    }

    /// Tool results are messages of their own and have to follow the request directly.
    private func user(_ message: Message, _ images: inout ImageBudget) -> [JSONValue] {
        var results: [JSONValue] = []
        var content: [JSONValue] = []
        for part in message.parts {
            switch part {
            case .text(let text): content.append(.text(text))
            case .image(let image): content.append(images.take(image))
            case .toolRequest: break
            case .toolResult(let id, let result):
                let answer = ToolAnswer(result)
                var resultContent = [JSONValue.text(answer.text)]
                if let image = answer.image.map({ images.take($0) }) {
                    if isOpenRouter {
                        resultContent.append(image)
                    } else {
                        content += [.text("Screenshot after tool call \(JSONValue.string(id).encodedText):"), image]
                    }
                }
                results.append(
                    .object([
                        "role": .string("tool"), "tool_call_id": .string(id),
                        "content": isOpenRouter ? .array(resultContent) : .string(answer.text),
                    ]))
            }
        }
        if !content.isEmpty {
            results.append(.object(["role": .string("user"), "content": .array(content)]))
        }
        return results
    }
}

/// Lets only the newest pictures through.
private struct ImageBudget {
    private var skipped: Int

    init(_ messages: [Message], limit: Int) {
        let count = messages.flatMap(\.parts).count { part in
            switch part {
            case .image: true
            case .toolResult(_, let result): result.screen?.image != nil
            case .text, .toolRequest: false
            }
        }
        skipped = max(0, count - limit)
    }

    mutating func take(_ image: ScreenImage) -> JSONValue {
        guard skipped == 0 else {
            skipped -= 1
            return .text("(older screenshot left out)")
        }
        return .object(["type": .string("image_url"), "image_url": .object(["url": .string(image.dataURL)])])
    }
}
