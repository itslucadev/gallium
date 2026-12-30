import Core
import Foundation
import Models

/// An agent installed on this Mac. It is started for the first request, or ahead of it with `prepare`, and stays for
/// follow-ups until it was idle for five minutes.
public final class LiveAgent: InstalledAgent {
    let host: AgentHost

    /// Nil if the provider is not an agent Gallium knows how to run safely.
    public convenience init?(_ provider: ModelProvider) {
        let drivers: [any AgentDriver] = [ClaudeCode(), Codex()] + ACPAgent.all
        guard let driver = drivers.first(where: { $0.provider.id == provider.id }) else { return nil }
        self.init(host: AgentHost(driver))
    }

    init(host: AgentHost) {
        self.host = host
    }

    public func isReady() async -> Bool {
        if case .ready = await host.status() { true } else { false }
    }

    public func status() async -> AgentStatus { await host.status() }

    public func models() async -> [String] { await host.models() }

    public func prepare(conversation: UUID, instructions: String, model: String?) async {
        await host.prepare(conversation: conversation, instructions: instructions, model: model)
    }

    public func stop() async { await host.stop() }

    public func run(_ turn: Turn, tools: any Toolbox) -> AsyncThrowingStream<AgentEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [host] in
                do {
                    try await host.run(turn, tools: tools) { continuation.yield($0) }
                    continuation.finish()
                } catch let problem as Problem {
                    continuation.finish(throwing: problem)
                } catch {
                    // Stopped, or replaced by a newer turn: nothing the user could do anything about.
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
