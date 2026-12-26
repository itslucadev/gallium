import Core
import Foundation
import Models
import Pilot

/// One task on one model route.
struct TaskLoop: Sendable {
    let turn: Turn
    let run: Run
    let tools: RunToolbox
    let speech: Speech
    let emit: @Sendable (PilotEvent) -> Void

    private static let maxRetries = 2

    // MARK: API: Gallium runs the loop

    func run(
        _ model: any ModelAPI, earlier: Transcript?, onInterruption: (Transcript) -> Void
    ) async throws {
        var transcript: Transcript
        if let earlier, let newest = turn.messages.last {
            transcript = Transcript(earlier.messages + [try await withScreen(newest)])
        } else {
            var messages = turn.messages
            if let newest = messages.popLast() { messages.append(try await withScreen(newest)) }
            transcript = Transcript(messages)
        }
        do {
            defer { finishSpeech() }
            try await loop(model, &transcript)
        } catch {
            if run.isStopped || Task.isCancelled { onInterruption(transcript) }
            throw error
        }
    }

    private func loop(_ model: any ModelAPI, _ transcript: inout Transcript) async throws {
        var retries = 0
        var hasNudged = false
        while true {
            try await run.checkpoint()
            var text = ""
            var isHeldBack = false
            var exchanges: [(request: ToolRequest, result: ToolResult)] = []
            do {
                let isStuck = tools.isStuck
                for try await event in model.reply(
                    to: request(transcript.messages), tools: isStuck ? [] : ToolDefinition.all)
                {
                    switch event {
                    case .usage(let usage): emit(.usage(usage))
                    case .text(let piece):
                        text += piece
                        // "Done" is not passed on while the last step has shown no effect.
                        if tools.needsCheck, !isStuck { isHeldBack = true } else { say(piece) }
                    case .toolRequest(let request):
                        // Runs right away, while the reply is still coming in.
                        exchanges.append((request, await perform(request)))
                        try await run.checkpoint()
                        if let problem = tools.problem { throw problem }
                    }
                }
                try await run.checkpoint()
                retries = 0
            } catch Problem.unavailable(let service) where retries < Self.maxRetries {
                try await run.checkpoint()
                // Said already and not repeatable, unless actions followed and the task just goes on.
                guard text.isEmpty || !exchanges.isEmpty else { throw Problem.unavailable(service: service) }
                retries += 1
                transcript.appendReply(text: text, exchanges)
                try await Task.sleep(for: .milliseconds(400 * retries))
                continue
            } catch {
                transcript.appendReply(text: text, exchanges)
                throw error
            }

            let wasStuck = tools.isStuck && exchanges.isEmpty
            transcript.appendReply(text: text, exchanges)
            if !exchanges.isEmpty {
                if isHeldBack { say(text) }
                continue
            }
            if wasStuck { throw Problem.stuck }
            if !hasNudged, isHeldBack || text.isEmpty {
                hasNudged = true
                transcript.append(try await nudge(isEmpty: text.isEmpty && !tools.needsCheck))
                continue
            }
            if isHeldBack { say(text) }
            return
        }
    }

    private func perform(_ request: ToolRequest) async -> ToolResult {
        do {
            return await tools.run(try ToolCall(request))
        } catch {
            return ToolResult(.failed, text: "Not executed, the call is malformed: \(error.reason).")
        }
    }

    // MARK: Agent: it runs its own loop on the tools

    func run(_ agent: any InstalledAgent, earlier: [String], onInterruption: () -> Void) async throws {
        var messages = turn.messages
        if let newest = messages.popLast() {
            var message = try await withScreen(newest)
            if !earlier.isEmpty {
                message = Message(.user, [.text(PilotPrompt.interrupted(earlier))] + message.parts)
            }
            messages.append(message)
        }
        do {
            defer { finishSpeech() }
            for attempt in 0..<2 {
                var heldBack = ""
                for try await event in agent.run(request(messages), tools: tools) {
                    try await run.checkpoint()
                    if let problem = tools.problem { throw problem }
                    if tools.ignoresStuck { throw Problem.stuck }
                    switch event {
                    case .usage(let usage): emit(.usage(usage))
                    case .text(let piece):
                        if attempt == 0, tools.needsCheck, !tools.isStuck {
                            heldBack += piece
                        } else {
                            if !heldBack.isEmpty { say(heldBack) }
                            heldBack = ""
                            say(piece)
                        }
                    }
                }
                try await run.checkpoint()
                if let problem = tools.problem { throw problem }
                if tools.isStuck { throw Problem.stuck }
                if heldBack.isEmpty { return }
                if !tools.needsCheck {
                    say(heldBack)
                    return
                }
                messages += [Message(.assistant, heldBack), try await nudge(isEmpty: false)]
            }
        } catch {
            if run.isStopped || Task.isCancelled { onInterruption() }
            throw error
        }
    }

    // MARK: Messages

    /// Passes text on without the marks, as far as the user should get it.
    private func say(_ text: String) {
        let visible = speech.add(text, actions: tools.actions)
        if !visible.isEmpty { emit(.text(visible)) }
    }

    private func finishSpeech() {
        let rest = speech.finish(isReached: tools.end(claim: speech.claim) == .reached)
        if !rest.isEmpty { emit(.text(rest)) }
    }

    private func request(_ messages: [Message]) -> Turn {
        Turn(
            conversation: turn.conversation, instructions: PilotPrompt.instructions(turn.instructions),
            messages: messages, model: turn.model)
    }

    /// Sending the first screen along saves the model one step.
    private func withScreen(_ message: Message) async throws -> Message {
        let view = try await tools.firstLook()
        try await run.checkpoint()
        return Message(message.role, message.parts + screenParts(view))
    }

    private func nudge(isEmpty: Bool) async throws -> Message {
        let view = try await tools.firstLook(isFresh: true)
        if let view { tools.reportCheck(view) }
        return Message(.user, [.text(isEmpty ? PilotPrompt.empty : PilotPrompt.check)] + screenParts(view))
    }

    private func screenParts(_ view: ScreenView?) -> [Message.Part] {
        guard let view else { return [] }
        return [.text(PilotPrompt.describe(view))] + (view.image.map { [.image($0)] } ?? [])
    }
}
