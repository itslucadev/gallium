import Core
import Foundation

/// The messages of one task for a model without a memory of its own. Keeps only the newest screens, so that a step
/// late in a task takes as long as an early one.
struct Transcript: Sendable {
    private static let maxImages = 2
    private static let maxScreens = 2
    /// Older steps beyond this are dropped; the request itself always stays.
    private static let maxStepMessages = 80

    /// The conversation up to and including the request.
    private(set) var head: [Message]
    private(set) var steps: [Message] = []

    init(_ messages: [Message]) {
        head = messages
        trim()
    }

    var messages: [Message] { head + steps }

    mutating func append(_ message: Message) {
        steps.append(message)
        trim()
    }

    /// A model may only see complete pairs of request and result.
    mutating func appendReply(text: String, _ exchanges: [(request: ToolRequest, result: ToolResult)]) {
        var parts: [Message.Part] = text.isEmpty ? [] : [.text(text)]
        parts += exchanges.map { .toolRequest($0.request) }
        if !parts.isEmpty { steps.append(Message(.assistant, parts)) }
        if !exchanges.isEmpty {
            steps.append(Message(.user, exchanges.map { .toolResult(id: $0.request.id, $0.result) }))
        }
        trim()
    }

    private mutating func trim() {
        if steps.count > Self.maxStepMessages {
            // Cut before an answer of the model, never between a request and its result.
            var start = steps.count - Self.maxStepMessages
            while start < steps.count, steps[start].role != .assistant { start += 1 }
            steps.removeFirst(start)
        }
        var images = 0
        var screens = 0
        func shorten(_ message: Message) -> Message {
            let parts = message.parts.reversed().map { part -> Message.Part in
                switch part {
                case .image:
                    images += 1
                    return images > Self.maxImages ? .text("(older screenshot removed)") : part
                case .toolResult(let id, let result):
                    guard let screen = result.screen else { return part }
                    screens += 1
                    if screen.image != nil { images += 1 }
                    if screens <= Self.maxScreens, images <= Self.maxImages { return part }
                    return .toolResult(
                        id: id, ToolResult(result.outcome, text: result.text + " (older screen removed)"))
                case .text(let text) where text.hasPrefix("[Gallium] The screen now."):
                    screens += 1
                    return screens > Self.maxScreens ? .text("(older screen removed)") : part
                default: return part
                }
            }
            return Message(message.role, parts.reversed())
        }
        steps = steps.reversed().map(shorten).reversed()
        head = head.reversed().map(shorten).reversed()
    }
}
