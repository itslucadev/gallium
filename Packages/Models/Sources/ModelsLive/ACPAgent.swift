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
    }

    static let all = [antigravity]
    private static let bridge = "tools.sh"

    let provider: ModelProvider
    let executableNames: [String]
    let statusArguments: [String]
    /// The mode in which the agent asks before every action.
    let mode: String?
    /// Arguments; may write configuration into the folder.
    let arguments: @Sendable (AgentFolder) throws -> [String]
    let environment: [String: String]
    /// Whether a call can only be one of Gallium's tools or harmless housekeeping in the agent's own folder.
    let isAllowed: @Sendable (Call, AgentFolder) -> Bool
    /// Whether the agent's own lock is proven to work; asked when the first tool call arrives.
    let isLocked: @Sendable (AgentFolder) -> Bool

    let usesToolServer = true

    func status(exitCode: Int32?, output: String) -> AgentStatus { exitCode == 0 ? .ready(.plan) : .signedOut }

    func launch(_ setup: AgentSetup) throws -> (arguments: [String], environment: [String: String]) {
        guard let server = setup.server else { throw Problem.unexpected(detail: "no tool server") }
        try setup.folder.write(ToolBridge.script(address: server.address), to: Self.bridge)
        return (
            try arguments(setup.folder),
            environment.merging([ToolBridge.secretVariable: server.secret.reveal()]) { $1 }
        )
    }

    func connect(_ process: AgentProcess, _ setup: AgentSetup) async throws -> any AgentSession {
        let peer = RPCPeer(process)
        peer.start { [self, folder = setup.folder] method, parameters in
            answer(method, parameters, folder, peer)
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
            agent: self, peer: peer, setup: setup, session: id,
            takesImages: agent["agentCapabilities"]?["promptCapabilities"]?["image"]?.flag == true)
    }

    /// Allows a call once if it is Gallium's; anything else is refused and ends the session.
    private func answer(
        _ method: String, _ parameters: JSONValue, _ folder: AgentFolder, _ peer: RPCPeer
    ) -> RPCPeer.Reply {
        guard method == "session/request_permission" else { return .refused }
        let isAllowed = Call(parameters["toolCall"]).map { self.isAllowed($0, folder) } ?? false
        let isLocked = isLocked(folder)
        if !isAllowed { peer.reportViolation("it asked for a tool of its own") }
        if !isLocked { peer.reportViolation("its lock does not work") }

        let wanted = isAllowed && isLocked ? "allow_once" : "reject_once"
        let option = parameters["options"]?.items?.first { $0["kind"]?.text == wanted }?["optionId"]
        guard let option else { return .result(.object(["outcome": .object(["outcome": .string("cancelled")])])) }
        return .result(.object(["outcome": .object(["outcome": .string("selected"), "optionId": option])]))
    }
}

extension ACPAgent.Call {
    init?(_ value: JSONValue?) {
        guard let name = value?["name"]?.text else { return nil }
        self.init(name: name, input: value?["rawInput"])
    }
}

private final class ACPSession: AgentSession {
    private let agent: ACPAgent
    private let peer: RPCPeer
    private let setup: AgentSetup
    private let session: JSONValue
    private let takesImages: Bool
    private let knowsInstructions = Mutex(false)

    init(agent: ACPAgent, peer: RPCPeer, setup: AgentSetup, session: JSONValue, takesImages: Bool) {
        self.agent = agent
        self.peer = peer
        self.setup = setup
        self.session = session
        self.takesImages = takesImages
    }

    func run(_ prompt: AgentPrompt, emit: @escaping @Sendable (AgentEvent) -> Void) async throws {
        await setup.desk.trust()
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
                    try check(update)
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

    /// A foreign call that was denied is harmless. One that went through means the agent's lock is open.
    private func check(_ update: JSONValue) throws {
        guard update["status"]?.text == "completed" else { return }
        guard let call = ACPAgent.Call(update), agent.isAllowed(call, setup.folder) else {
            throw Problem.untrusted(agent.provider, "it used a tool of its own")
        }
    }

    private static func usage(_ usage: JSONValue) -> Usage {
        let input = ["inputTokens", "cachedReadTokens", "cachedWriteTokens"]
            .reduce(0) { $0 + (usage[$1]?.integer ?? 0) }
        return Usage(inputTokens: input, outputTokens: usage["outputTokens"]?.integer ?? 0)
    }
}
