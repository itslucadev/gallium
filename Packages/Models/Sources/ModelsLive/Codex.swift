import Core
import Foundation
import Models
import Synchronization

/// Codex through its app server. It gets Gallium's tools directly, in an isolated thread that knows nothing of the
/// user's instructions, skills and tool servers.
struct Codex: AgentDriver {
    /// Everything that could act besides Gallium's tools.
    private static let disabled = [
        "plugins", "hooks", "apps", "shell_tool", "unified_exec", "view_image", "browser_use", "browser_use_external",
        "in_app_browser", "computer_use", "skill_mcp_dependency_install", "sleep_tool", "workspace_dependencies",
        "shell_snapshot",
    ]

    let provider = ModelProvider.codex
    let executableNames = ["codex"]
    let usesToolServer = false
    let statusArguments = ["login", "status"]

    func status(exitCode: Int32?, output: String) -> AgentStatus {
        guard exitCode == 0, output.contains("Logged in") else { return .signedOut }
        return .ready(output.contains("ChatGPT") ? .plan : .metered)
    }

    let modelArguments = ["debug", "models"]

    func models(output: String) -> [String] {
        (JSONValue(Data(output.utf8))?["models"]?.items ?? [])
            .filter { $0["visibility"]?.text == "list" }.compactMap { $0["slug"]?.text }
    }

    func launch(_ setup: AgentSetup) throws -> (arguments: [String], environment: [String: String]) {
        (["app-server"] + Self.disabled.flatMap { ["--disable", $0] }, [:])
    }

    func connect(_ process: AgentProcess, _ setup: AgentSetup) async throws -> any AgentSession {
        let peer = RPCPeer(process)
        let desk = setup.desk
        peer.start { method, parameters in await Self.answer(method, parameters, desk, peer) }
        _ = try await peer.call(
            "initialize",
            [
                "clientInfo": .object([
                    "name": .string("gallium"), "title": .string("Gallium"), "version": .string("1"),
                ]),
                "capabilities": .object(["experimentalApi": .bool(true)]),
            ])
        peer.notify("initialized")

        let account = try await peer.call("account/read", ["refreshToken": .bool(false)])
        if account["account"] == nil, account["requiresOpenaiAuth"]?.flag != false {
            throw Problem.notSignedIn(service: provider.name)
        }
        let tools = ToolDefinition.all.map { tool in
            JSONValue.object([
                "type": .string("function"), "name": .string(tool.name), "description": .string(tool.description),
                "inputSchema": tool.inputSchema,
            ])
        }
        let started = try await peer.call(
            "thread/start",
            [
                "cwd": .string(setup.folder.work.path(percentEncoded: false)), "ephemeral": .bool(true),
                "isolatedDynamicTools": .bool(true), "environments": .array([]), "dynamicTools": .array(tools),
                "baseInstructions": .string(setup.instructions), "developerInstructions": .string(""),
                "model": .string(setup.model), "sandbox": .string("read-only"),
                "approvalPolicy": .string("untrusted"),
            ])
        // Older versions ignore the field and would start a normal thread with the user's setup.
        guard started["isolatedDynamicTools"]?.flag == true else {
            throw Problem.untrusted(provider, "it did not confirm the isolation")
        }
        guard started["instructionSources"]?.items?.isEmpty == true,
            started["sandbox"]?["type"]?.text == "readOnly", let thread = started["thread"]?["id"]?.text
        else { throw Problem.untrusted(provider, "its thread is not isolated") }
        let servers = try await peer.call(
            "mcpServerStatus/list", ["threadId": .string(thread), "detail": .string("toolsAndAuthOnly")])
        guard servers["data"]?.items?.isEmpty == true else {
            throw Problem.untrusted(provider, "it has other tool servers")
        }
        return CodexSession(peer: peer, desk: desk, thread: thread)
    }

    /// Runs Gallium's tools and declines everything else.
    private static func answer(_ method: String, _ parameters: JSONValue, _ desk: ToolDesk, _ peer: RPCPeer) async
        -> RPCPeer.Reply
    {
        switch method {
        case "item/tool/call":
            guard parameters["namespace"] == nil, let name = parameters["tool"]?.text else { return .refused }
            let request = ToolRequest(
                id: parameters["callId"]?.text ?? "", name: name,
                arguments: (parameters["arguments"] ?? .object([:])).encodedText)
            let answer = ToolAnswer(await desk.run(request))
            var content = [JSONValue.object(["type": .string("inputText"), "text": .string(answer.text)])]
            if let image = answer.image {
                content.append(.object(["type": .string("inputImage"), "imageUrl": .string(image.dataURL)]))
            }
            return .result(.object(["success": .bool(!answer.isError), "contentItems": .array(content)]))
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            peer.reportViolation("it asked for a tool of its own")
            return .result(.object(["decision": .string("decline")]))
        case "mcpServer/elicitation/request":
            return .result(.object(["action": .string("decline"), "content": .null]))
        case "item/permissions/requestApproval", "execCommandApproval", "applyPatchApproval":
            peer.reportViolation("it asked for a tool of its own")
            return .refused
        default: return .refused
        }
    }
}

private final class CodexSession: AgentSession {
    /// What may happen in a turn. Anything unknown ends it.
    private static let harmless: Set = [
        "userMessage", "agentMessage", "reasoning", "plan", "contextCompaction", "dynamicToolCall",
    ]

    private let peer: RPCPeer
    private let desk: ToolDesk
    private let thread: String
    /// Codex reports the sum for the whole thread, not for the turn.
    private let reported = Mutex(Usage())

    init(peer: RPCPeer, desk: ToolDesk, thread: String) {
        self.peer = peer
        self.desk = desk
        self.thread = thread
    }

    func run(_ prompt: AgentPrompt, emit: @escaping @Sendable (AgentEvent) -> Void) async throws {
        await desk.trust()
        let images = prompt.images.map { image in
            JSONValue.object(["type": .string("image"), "url": .string(image.dataURL)])
        }
        let turn = peer.post(
            "turn/start",
            [
                "threadId": .string(thread), "effort": .string("low"),
                "input": .array([JSONValue.text(prompt.text)] + images),
            ])
        var answer = AnswerText()
        var message: String?
        var total: Usage?
        for await event in peer.messages {
            switch event {
            case .violation(let detail): throw Problem.untrusted(.codex, detail)
            case .answer(id: turn, .failure(let error)): throw error
            case .answer: break
            case .note("item/started", let note), .note("item/completed", let note):
                guard Self.harmless.contains(note["item"]?["type"]?.text ?? "") else {
                    throw Problem.untrusted(.codex, "it used a tool of its own")
                }
            case .note("item/agentMessage/delta", let note):
                if note["itemId"]?.text != message {
                    message = note["itemId"]?.text
                    answer.beginMessage()
                }
                if let piece = answer.piece(note["delta"]?.text ?? "") { emit(piece) }
            case .note("thread/tokenUsage/updated", let note):
                let sum = note["tokenUsage"]?["total"]
                total = Usage(
                    inputTokens: sum?["inputTokens"]?.integer ?? 0, outputTokens: sum?["outputTokens"]?.integer ?? 0)
            case .note("turn/completed", let note):
                if let total { emit(.usage(since(total))) }
                guard note["turn"]?["status"]?.text == "completed" else { throw Self.problem(note["turn"]?["error"]) }
                return
            case .note: break
            }
        }
        throw AgentEnded()
    }

    private func since(_ total: Usage) -> Usage {
        reported.withLock { reported in
            defer { reported = total }
            return Usage(
                inputTokens: max(0, total.inputTokens - reported.inputTokens),
                outputTokens: max(0, total.outputTokens - reported.outputTokens))
        }
    }

    private static func problem(_ error: JSONValue?) -> Problem {
        let service = ModelProvider.codex.name
        let info = error?["codexErrorInfo"]
        let kind = info?.text ?? info?.fields?.keys.first ?? ""
        if kind == "unauthorized" { return .notSignedIn(service: service) }
        if kind.hasSuffix("LimitExceeded") || kind == "sessionBudgetExceeded" { return .usageLimit(service: service) }
        if ["modelNotFound", "badRequest", "contextWindowExceeded"].contains(kind) {
            return .unexpected(detail: "\(service): \(kind)")
        }
        return Problem(service: service, status: nil, text: error?["message"]?.text ?? "").forSignIn
    }
}
