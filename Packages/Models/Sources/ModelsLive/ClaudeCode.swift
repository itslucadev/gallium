import Core
import Foundation
import Models
import Synchronization

/// Claude Code with its own loop, its own tools off and Gallium's tools over MCP.
struct ClaudeCode: AgentDriver {
    static let toolPrefix = "mcp__\(MCPServer.name)__"

    let provider = ModelProvider.claudeCode
    let executableNames = ["claude"]
    let usesToolServer = true
    let statusArguments = ["auth", "status"]

    func status(exitCode: Int32?, output: String) -> AgentStatus {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"),
            let answer = JSONValue(Data(output[start...end].utf8)), answer["loggedIn"]?.flag == true
        else { return .signedOut }
        return .ready(answer["authMethod"]?.text == "claude.ai" ? .plan : .metered)
    }

    let modelArguments: [String] = []

    /// Claude Code has no command for it.
    func models(output: String) -> [String] {
        ["claude-haiku-5-5", "claude-sonnet-5-6", "claude-opus-5-6", "claude-fable-5-2"]
    }

    func launch(_ setup: AgentSetup) throws -> (arguments: [String], environment: [String: String]) {
        guard let server = setup.server else { throw Problem.unexpected(detail: "no tool server") }
        // Claude Code puts in the secret itself, so it stays out of the argument list, which every user can read.
        let configuration = JSONValue.object([
            "mcpServers": .object([
                MCPServer.name: .object([
                    "type": .string("http"), "url": .string(server.address),
                    "headers": .object(["Authorization": .string("Bearer ${\(ToolBridge.secretVariable)}")]),
                ])
            ])
        ])
        let arguments = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--include-partial-messages", "--model", setup.model, "--effort", "low", "--no-session-persistence",
            "--setting-sources", "", "--strict-mcp-config", "--tools", "", "--disable-slash-commands", "--no-chrome",
            "--permission-mode", "dontAsk", "--permission-prompts", "none", "--allowedTools", "\(Self.toolPrefix)*",
            "--system-prompt", setup.instructions, "--mcp-config", configuration.encodedText,
        ]
        let environment = [
            ToolBridge.secretVariable: server.secret.reveal(),
            "ENABLE_TOOL_SEARCH": "false",
            "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ]
        return (arguments, environment)
    }

    /// Nothing to wait for: Claude Code reports its tools only after the first message.
    func connect(_ process: AgentProcess, _ setup: AgentSetup) async throws -> any AgentSession {
        ClaudeSession(process: process, desk: setup.desk)
    }
}

private final class ClaudeSession: AgentSession {
    private static let tools = Set(ToolDefinition.all.map { ClaudeCode.toolPrefix + $0.name })

    private let process: AgentProcess
    private let desk: ToolDesk
    /// Claude Code reports the price of the whole session, not of the turn.
    private let reportedCost = Mutex(Decimal(0))

    init(process: AgentProcess, desk: ToolDesk) {
        self.process = process
        self.desk = desk
    }

    func run(_ prompt: AgentPrompt, emit: @escaping @Sendable (AgentEvent) -> Void) async throws {
        process.send(Self.message(prompt).encoded)
        let sent = ContinuousClock.now
        var hasReplied = false
        var answer = AnswerText()
        var isChecked = false
        var failure: String?
        for await line in process.lines {
            guard let event = JSONValue(line) else { continue }
            switch event["type"]?.text {
            case "system" where event["subtype"]?.text == "init":
                try Self.check(event)
                isChecked = true
                await desk.trust()
            case "system" where event["subtype"]?.text == "api_retry":
                AgentTiming.retried(attempt: event["attempt"]?.integer ?? 0, status: event["error_status"]?.integer)
            case "stream_event" where event["parent_tool_use_id"] == nil:
                if !hasReplied { AgentTiming.replied(after: .now - sent) }
                hasReplied = true
                let part = event["event"]
                if let block = part?["content_block"] { try Self.check(block: block) }
                if part?["type"]?.text == "content_block_start", part?["content_block"]?["type"]?.text == "text" {
                    answer.beginMessage()
                }
                if part?["type"]?.text == "content_block_delta", let text = part?["delta"]?["text"]?.text,
                    let piece = answer.piece(text)
                {
                    emit(piece)
                }
            case "assistant":
                failure = event["error"]?.text ?? failure
                for block in event["message"]?["content"]?.items ?? [] { try Self.check(block: block) }
            case "result":
                if let usage = usage(event) { emit(.usage(usage)) }
                guard event["is_error"]?.flag == false else { throw Self.problem(event, failure) }
                guard isChecked else { throw Problem.untrusted(.claudeCode, "it did not report its tools") }
                return
            default: break
            }
        }
        throw AgentEnded()
    }

    /// Fails closed: exactly Gallium's tools, from Gallium's server, and nobody to approve anything else.
    private static func check(_ event: JSONValue) throws {
        guard let reported = event["tools"]?.items?.map({ $0.text ?? "?" }), let servers = event["mcp_servers"]?.items
        else { throw Problem.untrusted(.claudeCode, "it did not report its tools") }
        guard Set(reported).isSubset(of: tools) else {
            throw Problem.untrusted(.claudeCode, "it has tools of its own")
        }
        guard servers.count == 1, servers[0]["name"]?.text == MCPServer.name else {
            throw Problem.untrusted(.claudeCode, "it has other tool servers")
        }
        guard event["permissionMode"]?.text == "dontAsk" else {
            throw Problem.untrusted(.claudeCode, "its permission mode is wrong")
        }
        guard servers[0]["status"]?.text == "connected", Set(reported) == tools else {
            throw Problem.unexpected(detail: "Claude Code did not reach Gallium's tools")
        }
    }

    /// Covers tools that run at the provider, too: their blocks have types of their own.
    private static func check(block: JSONValue) throws {
        guard let type = block["type"]?.text, type.contains("tool") else { return }
        guard type == "tool_use", tools.contains(block["name"]?.text ?? "") else {
            throw Problem.untrusted(.claudeCode, "it used a tool of its own")
        }
    }

    private static func problem(_ event: JSONValue, _ failure: String?) -> Problem {
        let service = ModelProvider.claudeCode.name
        switch failure {
        case "authentication_failed", "oauth_org_not_allowed": return .notSignedIn(service: service)
        case "billing_error", "rate_limit": return .usageLimit(service: service)
        default:
            let status = event["api_error_status"]?.integer
            return Problem(service: service, status: status, text: event["result"]?.text ?? "").forSignIn
        }
    }

    private func usage(_ event: JSONValue) -> Usage? {
        guard let usage = event["usage"] else { return nil }
        let input = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .reduce(0) { $0 + (usage[$1]?.integer ?? 0) }
        let cost = event["total_cost_usd"]?.decimal.map { total in
            reportedCost.withLock { reported in
                defer { reported = total }
                return max(0, total - reported)
            }
        }
        return Usage(inputTokens: input, outputTokens: usage["output_tokens"]?.integer ?? 0, costInUSD: cost)
    }

    private static func message(_ prompt: AgentPrompt) -> JSONValue {
        let images = prompt.images.map { image in
            JSONValue.object([
                "type": .string("image"),
                "source": .object([
                    "type": .string("base64"), "media_type": .string(image.format.rawValue),
                    "data": .string(image.data.base64EncodedString()),
                ]),
            ])
        }
        return .object([
            "type": .string("user"),
            "message": .object([
                "role": .string("user"), "content": .array([JSONValue.text(prompt.text)] + images),
            ]),
        ])
    }
}
