import Core
import Foundation
import Models
import Synchronization

/// Any agent that speaks the Agent Client Protocol. A further agent is one more value like `antigravity` in `all`.
struct ACPAgent: AgentDriver {
    /// A tool call as the agent describes it. Its title is left out on purpose: for a shell command it is the command
    /// itself, so the agent could write anything there.
    struct Call {
        let name: String
        let input: JSONValue?

        /// The name for an error message, if it is one and not some content.
        var label: String { name.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) == nil ? "" : ": \(name)" }
    }

    static let all = [antigravity]
    private static let bridge = "tools.sh"

    let provider: ModelProvider
    let executableNames: [String]
    let statusArguments: [String]
    let modelArguments: [String]
    /// What the status says when the user's plan pays; anything else counts as billed by use.
    let planMark: String
    /// The mode in which the agent asks before every action.
    let mode: String?
    /// Arguments; may write configuration into the folder.
    let arguments: @Sendable (AgentFolder) throws -> [String]
    let environment: [String: String]
    /// Whether a call can only be one of Gallium's tools or harmless housekeeping in the agent's own folder.
    let isAllowed: @Sendable (Call, AgentFolder) -> Bool
    /// The agent's own lock, if it has tools that cannot all be taken away.
    let lock: ACPLock?

    let usesToolServer = true

    func status(exitCode: Int32?, output: String) -> AgentStatus {
        guard exitCode == 0 else { return .signedOut }
        return .ready(output.contains(planMark) ? .plan : .metered)
    }

    /// One model per line: its name, a tab and a title. Other lines say what the agent is doing.
    func models(output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            return parts.count == 2 ? String(parts[0]) : nil
        }
    }

    func launch(_ setup: AgentSetup) throws -> (arguments: [String], environment: [String: String]) {
        guard let server = setup.server else { throw Problem.unexpected(detail: "no tool server") }
        try setup.folder.write(ToolBridge.script(address: server.address), to: Self.bridge)
        return (
            try arguments(setup.folder),
            environment.merging([ToolBridge.secretVariable: server.secret.reveal()]) { $1 }
        )
    }

    func connect(_ process: AgentProcess, _ setup: AgentSetup) async throws -> any AgentSession {
        try await lock?.test(setup.folder)
        let peer = RPCPeer(process)
        let check = ACPCallCheck(self, setup.folder)
        peer.start { [desk = setup.desk] method, parameters in
            await Self.answer(method, parameters, check, desk, peer)
        }
        let agent = try await peer.call(
            "initialize",
            [
                "protocolVersion": .number(1),
                "clientInfo": .object([
                    "name": .string("gallium"), "title": .string("Gallium"), "version": .string("1"),
                ]),
                // The agent must not reach files or a terminal through Gallium either.
                "clientCapabilities": .object([
                    "fs": .object(["readTextFile": .bool(false), "writeTextFile": .bool(false)]),
                    "terminal": .bool(false),
                ]),
            ])
        guard agent["protocolVersion"]?.integer == 1 else {
            throw Problem.unexpected(detail: "\(provider.name) speaks another protocol version")
        }

        let started = try await peer.call(
            "session/new",
            [
                "cwd": .string(setup.folder.work.path(percentEncoded: false)),
                "mcpServers": .array([
                    .object([
                        "name": .string(MCPServer.name), "command": .string("/bin/bash"),
                        "args": .array([.string(setup.folder.path(Self.bridge))]), "env": .array([]),
                    ])
                ]),
            ])
        guard let session = started["sessionId"]?.text else {
            throw Problem.unexpected(detail: "\(provider.name) opened no session")
        }
        let id = JSONValue.string(session)
        if !setup.model.isEmpty {
            _ = try await peer.call(
                "session/set_config_option",
                ["sessionId": id, "configId": .string("model"), "value": .string(setup.model)])
        }
        if let mode { _ = try await peer.call("session/set_mode", ["sessionId": id, "modeId": .string(mode)]) }
        return ACPSession(
            agent: self, peer: peer, setup: setup, check: check, session: id,
            takesImages: agent["agentCapabilities"]?["promptCapabilities"]?["image"]?.flag == true)
    }

    /// Allows a call once if it is proven to be Gallium's; anything else is refused and ends the session.
    private static func answer(
        _ method: String, _ parameters: JSONValue, _ check: ACPCallCheck, _ desk: ToolDesk, _ peer: RPCPeer
    ) async -> RPCPeer.Reply {
        guard method == "session/request_permission" else {
            // Files and terminals were never offered.
            peer.reportViolation("it asked for something Gallium does not offer")
            return .refused
        }
        let isPermitted: Bool
        do {
            try check.permit(parameters["toolCall"])
            isPermitted = true
            await desk.trust()
        } catch {
            isPermitted = false
            peer.reportViolation(error.reason)
        }
        let wanted = isPermitted ? "allow_once" : "reject_once"
        let option = parameters["options"]?.items?.first { $0["kind"]?.text == wanted }?["optionId"]
        guard let option else { return .result(.object(["outcome": .object(["outcome": .string("cancelled")])])) }
        return .result(.object(["outcome": .object(["outcome": .string("selected"), "optionId": option])]))
    }
}

private final class ACPSession: AgentSession {
    private let agent: ACPAgent
    private let peer: RPCPeer
    private let setup: AgentSetup
    private let check: ACPCallCheck
    private let session: JSONValue
    private let takesImages: Bool
    private let knowsInstructions = Mutex(false)

    init(
        agent: ACPAgent, peer: RPCPeer, setup: AgentSetup, check: ACPCallCheck, session: JSONValue, takesImages: Bool
    ) {
        self.agent = agent
        self.peer = peer
        self.setup = setup
        self.check = check
        self.session = session
        self.takesImages = takesImages
    }

    func run(_ prompt: AgentPrompt, emit: @escaping @Sendable (AgentEvent) -> Void) async throws {
        // With a lock, tools wait until it has proven itself on the first call.
        if agent.lock == nil { await setup.desk.trust() }
        // The protocol has no place for instructions, so they come before the first request.
        let isFirst = knowsInstructions.withLock { knows in
            defer { knows = true }
            return !knows
        }
        var content = [JSONValue.text(isFirst ? "\(setup.instructions)\n\n\(prompt.text)" : prompt.text)]
        if takesImages {
            content += prompt.images.map { image in
                .object([
                    "type": .string("image"), "mimeType": .string(image.format.rawValue),
                    "data": .string(image.data.base64EncodedString()),
                ])
            }
        }
        let turn = peer.post("session/prompt", ["sessionId": session, "prompt": .array(content)])

        var answer = AnswerText()
        for await message in peer.messages {
            switch message {
            case .violation(let detail): throw Problem.untrusted(agent.provider, detail)
            case .note("session/update", let note):
                guard let update = note["update"] else { break }
                switch update["sessionUpdate"]?.text {
                case "agent_message_chunk":
                    if let piece = answer.piece(update["content"]?["text"]?.text ?? "") { emit(piece) }
                case "tool_call", "tool_call_update":
                    answer.beginMessage()
                    do {
                        try check.observe(update)
                    } catch {
                        throw Problem.untrusted(agent.provider, error.reason)
                    }
                default: break
                }
            case .note: break
            case .answer(id: turn, let result):
                let end = try result.get()
                if let usage = end["usage"] { emit(.usage(Self.usage(usage))) }
                switch end["stopReason"]?.text {
                case "end_turn", "max_tokens", "refusal": return
                case "max_turn_requests": throw Problem.stuck
                default: throw AgentEnded()
                }
            case .answer: break
            }
        }
        throw AgentEnded()
    }

    private static func usage(_ usage: JSONValue) -> Usage {
        let input = ["inputTokens", "cachedReadTokens", "cachedWriteTokens"]
            .reduce(0) { $0 + (usage[$1]?.integer ?? 0) }
        return Usage(inputTokens: input, outputTokens: usage["outputTokens"]?.integer ?? 0)
    }
}
