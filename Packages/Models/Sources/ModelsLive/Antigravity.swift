import Core
import Foundation
import Models

extension ACPAgent {
    private static let home = "home"
    private static let gate = "gate.sh"
    private static let gateRan = "gate-ran"
    /// Where Antigravity keeps the descriptions of Gallium's tools and the pictures they return.
    private static let ownFolders = [
        "\(home)/antigravity-cli/mcp/\(MCPServer.name)/", "\(home)/antigravity-cli/brain/",
    ]

    /// Antigravity runs unmodified, with an empty configuration folder of its own and a hook that denies every tool
    /// but Gallium's. Without the hook it would search the web without asking.
    static let antigravity = ACPAgent(
        provider: .antigravity,
        executableNames: ["agy"],
        statusArguments: ["login", "--status"],
        mode: "default",
        arguments: { folder in
            try folder.write(gateScript(folder), to: gate)
            let hook = JSONValue.object([
                "type": .string("command"), "command": .string("/bin/sh \(quoted(folder.path(gate)))"),
            ])
            let hooks = JSONValue.object([
                "gate": .object([
                    "PreToolUse": .array([.object(["matcher": .string(".*"), "hooks": .array([hook])])])
                ])
            ])
            try folder.write(hooks.encodedText, to: "\(home)/config/hooks.json")
            return [
                "acp", "--sandbox", "--disable-telemetry", "--gemini-dir", folder.path(home), "--log-file",
                folder.path("agent.log"),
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
        // The hook fails open when it crashes, so it has to leave proof that it ran.
        isLocked: { FileManager.default.fileExists(atPath: $0.path(gateRan)) })

    /// Answers "deny" unless the call is clearly allowed. Has to say the same as `isAllowed`.
    private static func gateScript(_ folder: AgentFolder) -> String {
        """
        #!/bin/sh
        call=$(cat)
        field() { printf '%s' "$call" | /usr/bin/plutil -extract "toolCall.$1" raw -o - - 2>/dev/null; }
        : > \(quoted(folder.path(gateRan)))
        verdict=deny
        case "$(field name)" in
          call_mcp_tool) [ "$(field args.ServerName)" = \(MCPServer.name) ] && verdict=allow ;;
          mcp_\(MCPServer.name)_*) verdict=allow ;;
          read_file)
            case "$(field args.Path)" in
              *..*) ;;
              \(ownFolders.map { quoted(folder.path($0)) + "*" }.joined(separator: "|"))) verdict=allow ;;
            esac ;;
        esac
        printf '{"decision":"%s","reason":"Only the gallium tools are available."}\\n' "$verdict"
        """
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
