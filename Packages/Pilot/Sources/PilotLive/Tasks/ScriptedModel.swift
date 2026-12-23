#if DEBUG
    import Core
    import Foundation
    import Models
    import Synchronization

    /// Stands in for the main model in deterministic end-to-end runs. Its steps go through the same toolbox and gate.
    ///
    /// The script is a JSON file: `{"steps": [{"tool": "click", "arguments": {"element": "@Send"}}], "answer": "Done."}`.
    /// `@Send` means the first element on the current screen whose label starts with "Send".
    public final class ScriptedModel: ModelAPI {
        private struct Script: Decodable {
            struct Step: Decodable {
                let tool: String
                let arguments: [String: JSONValue]?
            }
            let steps: [Step]
            let answer: String
        }

        private let script: Script
        private let next = Mutex(0)

        public init(file: URL) throws {
            script = try JSONDecoder().decode(Script.self, from: Data(contentsOf: file))
        }

        public func check() async throws {}

        public func reply(to turn: Turn, tools: [ToolDefinition]) -> AsyncThrowingStream<ModelEvent, any Error> {
            let index = next.withLock { next in
                defer { next += 1 }
                return next
            }
            return AsyncThrowingStream { continuation in
                if !tools.isEmpty, script.steps.indices.contains(index) {
                    let step = script.steps[index]
                    let arguments = (step.arguments ?? [:]).mapValues { value -> JSONValue in
                        guard case .string(let text) = value, text.hasPrefix("@") else { return value }
                        return .string(Self.element(named: text.dropFirst(), in: turn) ?? "missing")
                    }
                    let json = (try? JSONEncoder().encode(arguments)).map { String(decoding: $0, as: UTF8.self) } ?? ""
                    continuation.yield(
                        .toolRequest(ToolRequest(id: "step-\(index)", name: step.tool, arguments: json)))
                } else {
                    continuation.yield(.text(script.answer))
                }
                continuation.finish()
            }
        }

        /// Looks at the newest screen first. The one sent with the request is text: `e1 Button "Send" at 10,20`.
        private static func element(named label: Substring, in turn: Turn) -> String? {
            for part in turn.messages.flatMap(\.parts).reversed() {
                switch part {
                case .toolResult(_, let result):
                    guard let screen = result.screen else { continue }
                    return screen.elements.first { $0.label.hasPrefix(label) }?.id
                case .text(let text) where text.hasPrefix("[Gallium] The screen now."):
                    return text.split(separator: "\n").first { $0.contains("\"\(label)") }?
                        .split(separator: " ").first.map(String.init)
                default: continue
                }
            }
            return nil
        }
    }
#endif
