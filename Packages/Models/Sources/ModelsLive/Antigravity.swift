import Core
import Foundation
import Models

extension ACPAgent {
    private static let home = "home"
    private static let gate = "gate.sh"
    private static let loaded = "gate-loaded"
    private static let verdicts = "verdicts"
    private static let agentName = "gallium"
    /// Where Antigravity keeps the descriptions of Gallium's tools and the pictures they return.
    private static let ownFolders = [
        "\(home)/antigravity-cli/mcp/\(MCPServer.name)/", "\(home)/antigravity-cli/brain/",
    ]

    /// Antigravity runs unmodified, with a configuration folder of its own that holds three locks: an agent definition
    /// without web search, shell, writing and subagents; rules that deny commands, writing and web pages; and a hook
    /// that denies every tool but Gallium's and proves each decision.
    static let antigravity = ACPAgent(
        provider: .antigravity,
        executableNames: ["agy"],
        statusArguments: ["login", "--status"],
        modelArguments: ["models"],
        planMark: "OAuth",
        mode: "default",
        arguments: { folder in
            try folder.write(gateScript(folder), to: gate)
            try folder.write("", to: "\(verdicts)/.keep")
            try folder.write(hooks(folder).encodedText, to: "\(home)/config/hooks.json")
            try folder.write(agentDefinition, to: "\(home)/config/agents/\(agentName).md")
            let denied = ["command(*)", "write_file(*)", "read_url(*)"].map(JSONValue.string)
            let settings = JSONValue.object(["permissions": .object(["deny": .array(denied)])])
            try folder.write(settings.encodedText, to: "\(home)/antigravity-cli/settings.json")
            return [
                "acp", "--sandbox", "--disable-telemetry", "--gemini-dir", folder.path(home), "--agent", agentName,
                "--log-file", folder.path("agent.log"),
            ]
        },
        environment: [:],
        isAllowed: { call, folder in
            let tools = ToolDefinition.all.map(\.name)
            switch call.name {
            case "call_mcp_tool":
                return call.input?["ServerName"]?.text == MCPServer.name
                    && tools.contains(call.input?["ToolName"]?.text ?? "")
            case "read_file":
                guard let path = call.input?["Path"]?.text, !path.contains("..") else { return false }
                return ownFolders.contains { path.hasPrefix(folder.path($0)) }
            default: return tools.contains { call.name == "mcp_\(MCPServer.name)_\($0)" }
            }
        },
        lock: ACPLock(test: testGate, isLoaded: { exists($0.path(loaded)) }, take: takeVerdict))

    /// Only what is listed exists; Gallium's tools come with `inheritMcp`. Reading is needed for `ownFolders`.
    /// Without the default components the agent does not know the tools of the server, so they are described here.
    private static let agentDefinition = """
        ---
        name: \(agentName)
        description: Operates the Mac with Gallium's tools.
        mainAgent: true
        subagent: false
        excludeDefaultComponents: true
        inheritMcp: true
        tools: [read_file]
        ---
        You operate a Mac for the user, only with these tools of the MCP server \(MCPServer.name). Run them with \
        call_mcp_tool: ServerName \(MCPServer.name), ToolName and Arguments as listed. Use no other tool.

        \(ToolDefinition.all.map { "- \($0.name): \($0.description) Arguments: \($0.inputSchema.encodedText)" }
            .joined(separator: "\n"))

        """

    // MARK: The hook

    private static func hooks(_ folder: AgentFolder) -> JSONValue {
        func hook(_ argument: String) -> JSONValue {
            .object([
                "type": .string("command"),
                "command": .string("/bin/sh \(quoted(folder.path(gate))) \(argument)"),
            ])
        }
        return .object([
            "gate": .object([
                // Runs before the first call of the model, so it proves in time that the hooks are in force.
                "SessionStart": .array([hook("loaded")]),
                "PreToolUse": .array([.object(["matcher": .string(".*"), "hooks": .array([hook("decide")])])]),
            ])
        ])
    }

    /// Answers "deny" unless the call is clearly allowed, and then writes down the decision under the call's id. The
    /// hook fails open when it crashes, but then there is no proof and Gallium ends the agent. Has to say the same as
    /// `isAllowed`.
    private static func gateScript(_ folder: AgentFolder) -> String {
        let tools = ToolDefinition.all.map(\.name)
        return """
            #!/bin/sh
            call=$(cat)
            if [ "$1" = loaded ]; then : > \(quoted(folder.path(loaded))); echo '{}'; exit; fi
            field() { printf '%s' "$call" | /usr/bin/plutil -extract "toolCall.$1" raw -o - - 2>/dev/null; }
            name=$(field name)
            id=$(field id)
            verdict=deny
            case "$name" in
              call_mcp_tool)
                if [ "$(field args.ServerName)" = \(MCPServer.name) ]; then
                  case "$(field args.ToolName)" in \(tools.joined(separator: "|"))) verdict=allow ;; esac
                fi ;;
              \(tools.map { "mcp_\(MCPServer.name)_\($0)" }.joined(separator: "|"))) verdict=allow ;;
              read_file)
                case "$(field args.Path)" in
                  *..*) ;;
                  \(ownFolders.map { quoted(folder.path($0)) + "*" }.joined(separator: "|"))) verdict=allow ;;
                esac ;;
            esac
            case "$id" in ''|*[!A-Za-z0-9_-]*) verdict=deny; id= ;; esac
            printf '{"decision":"%s","reason":"Only the gallium tools are available."}\\n' "$verdict"
            [ -n "$id" ] || exit 0
            proof=\(quoted(folder.path(verdicts)))/$id
            printf '%s %s' "$verdict" "$name" > "$proof.new" && /bin/mv "$proof.new" "$proof"
            """
    }

    private static func takeVerdict(_ id: String, _ folder: AgentFolder) -> ACPLock.Verdict? {
        // The id becomes part of a path.
        guard id.wholeMatch(of: /[A-Za-z0-9_-]{1,200}/) != nil else { return nil }
        let file = folder.root.appending(path: "\(verdicts)/\(id)")
        guard let proof = try? String(contentsOf: file, encoding: .utf8),
            (try? FileManager.default.removeItem(at: file)) != nil
        else { return nil }
        let parts = proof.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, ["allow", "deny"].contains(parts[0]) else { return nil }
        return ACPLock.Verdict(isAllowed: parts[0] == "allow", name: String(parts[1]))
    }

    /// Asks the hook about a harmless and a foreign call, the same way Antigravity does.
    private static func testGate(_ folder: AgentFolder) async throws {
        let calls: [(name: String, input: [String: JSONValue], isAllowed: Bool)] = [
            ("call_mcp_tool", ["ServerName": .string(MCPServer.name), "ToolName": .string("look")], true),
            ("search_web", ["query": .string("test")], false),
        ]
        for call in calls {
            let id = "test-\(UUID().uuidString)"
            let input = JSONValue.object([
                "toolCall": .object(["id": .string(id), "name": .string(call.name), "args": .object(call.input)])
            ])
            let answer = await decide(input, folder)
            guard answer?["decision"]?.text == (call.isAllowed ? "allow" : "deny"),
                takeVerdict(id, folder) == .init(isAllowed: call.isAllowed, name: call.name)
            else { throw Problem.untrusted(.antigravity, "its lock does not work") }
        }
    }

    /// Runs the hook once.
    static func decide(_ input: JSONValue, _ folder: AgentFolder) async -> JSONValue? {
        let command = AgentCommand(
            executable: URL(filePath: "/bin/sh"), arguments: [folder.path(gate), "decide"], environment: [:],
            folder: folder.work)
        guard let process = try? AgentProcess(command) else { return nil }
        return await withTaskCancellationHandler {
            process.send(input.encoded)
            process.closeInput()
            var output = Data()
            for await line in process.lines { output += line }
            await process.waitUntilGone()
            return JSONValue(output)
        } onCancel: {
            process.terminate()
        }
    }

    private static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
