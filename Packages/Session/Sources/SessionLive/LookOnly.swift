import Core
import Foundation
import Models

extension ModelRoute {
    /// The same model, but it can only look, ask and show a plan. For questions, so that an answer never changes anything.
    var lookingOnly: ModelRoute {
        switch self {
        case .agent(let agent): .agent(LookOnlyAgent(agent: agent))
        case .api(let api): .api(LookOnlyAPI(api: api))
        }
    }
}

private struct LookOnlyAgent: InstalledAgent {
    let agent: any InstalledAgent

    func isReady() async -> Bool { await agent.isReady() }
    func status() async -> AgentStatus { await agent.status() }
    func stop() async { await agent.stop() }

    func prepare(conversation: UUID, instructions: String, model: String?) async {
        await agent.prepare(conversation: conversation, instructions: instructions, model: model)
    }

    func run(_ turn: Turn, tools: any Toolbox) -> AsyncThrowingStream<AgentEvent, any Error> {
        agent.run(turn, tools: LookOnlyToolbox(tools: tools))
    }
}

private struct LookOnlyToolbox: Toolbox {
    let tools: any Toolbox

    func run(_ call: ToolCall) async -> ToolResult {
        switch call {
        case .look, .ask, .plan: await tools.run(call)
        default: ToolResult(.refused, text: "Not available while answering a question. Nothing was done.")
        }
    }
}

private struct LookOnlyAPI: ModelAPI {
    private static let allowed: Set = ["look", "ask", "plan"]

    let api: any ModelAPI

    func check() async throws { try await api.check() }

    func reply(to turn: Turn, tools: [ToolDefinition]) -> AsyncThrowingStream<ModelEvent, any Error> {
        let events = api.reply(to: turn, tools: tools.filter { Self.allowed.contains($0.name) })
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events { continuation.yield(Self.checked(event)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A tool that was not offered becomes an unknown one, which is reported to the model and never executed.
    private static func checked(_ event: ModelEvent) -> ModelEvent {
        guard case .toolRequest(let request) = event, !allowed.contains(request.name) else { return event }
        return .toolRequest(ToolRequest(id: request.id, name: "not_available", arguments: "{}"))
    }
}
