import Core
import Foundation
import Models
import Testing

@testable import ModelsLive

// MARK: Codex

private struct CodexScript {
    var account = #"{"account":{"type":"chatgpt"},"requiresOpenaiAuth":true}"#
    var thread =
        #"{"isolatedDynamicTools":true,"instructionSources":[],"sandbox":{"type":"readOnly"},"thread":{"id":"t"}}"#
    var servers = #"{"data":[]}"#
    var turn = #"note turn/completed '{"turn":{"status":"completed"}}'"#

    /// The app server as recorded; ids are counted like Gallium counts them.
    var text: String {
        """
        answer() { say "{\\"id\\":$1,\\"result\\":$2}"; }
        note() { say "{\\"method\\":\\"$1\\",\\"params\\":$2}"; }
        hear; answer 1 '{}'
        hear; hear; answer 2 '\(account)'
        hear; answer 3 '\(thread)'
        hear; answer 4 '\(servers)'
        while hear; do
        n=$((n+1)); answer $((4+n)) '{}'
        \(turn)
        done
        """
    }
}

@Test func codexActsAndAnswers() async throws {
    var codex = CodexScript()
    codex.turn = """
        note item/started '{"item":{"type":"dynamicToolCall"}}'
        say '{"id":0,"method":"item/tool/call","params":{"tool":"open_app","callId":"c","arguments":{"app":"Notes"}}}'; hear
        say '{"id":"x","method":"item/commandExecution/requestApproval","params":{}}'; hear
        say '{"id":9,"method":"account/chatgptAuthTokens/refresh","params":{}}'; hear
        note item/agentMessage/delta '{"itemId":"a","delta":"Opened"}'
        note item/agentMessage/delta '{"itemId":"a","delta":"."}'
        note item/agentMessage/delta '{"itemId":"b","delta":"Done."}'
        note thread/tokenUsage/updated "{\\"tokenUsage\\":{\\"total\\":{\\"inputTokens\\":${n}00,\\"outputTokens\\":${n}0}}}"
        note turn/completed '{"turn":{"status":"completed"}}'
        """
    let script = try ScriptedAgent(Codex(), codex.text)
    defer { script.remove() }
    let agent = script.agent()
    let tools = FakeToolbox(result: ToolResult(.done, screen: screen))
    let id = UUID()
    let first = turn("Open Notes", in: id)
    let answers = try await events(agent.run(first, tools: tools))
    #expect(tools.calls == [.openApp("Notes")])
    #expect(text(answers) == "Opened.\n\nDone.")
    #expect(answers.last == .usage(Usage(inputTokens: 100, outputTokens: 10)))

    let heard = script.note("heard").split(separator: "\n").compactMap { JSONValue(Data($0.utf8)) }
    let start = try #require(heard.first { $0["method"]?.text == "thread/start" }?["params"])
    #expect(start["isolatedDynamicTools"] == .bool(true))
    #expect(start["environments"] == .array([]))
    #expect(start["sandbox"] == .string("read-only"))
    #expect(start["dynamicTools"]?.items?.compactMap { $0["name"]?.text } == ToolDefinition.all.map(\.name))
    let call = try #require(heard.first { $0["id"] == .number(0) }?["result"])
    #expect(call["success"] == .bool(true))
    #expect(call["contentItems"]?.items?.last?["imageUrl"] == .string(pixel.dataURL))
    #expect(heard.first { $0["id"] == .string("x") }?["result"]?["decision"] == .string("decline"))
    #expect(heard.first { $0["id"] == .number(9) && $0["method"] == nil }?["error"] != nil)
    #expect(script.note("arguments").contains("shell_tool"))
    #expect(!script.note("environment").contains("GALLIUM_MCP_SECRET"))

    // The agent reports the sum of the thread.
    let more = turn("More", in: id, earlier: first.messages + [Message(.assistant, "Done.")])
    #expect(try await events(agent.run(more, tools: tools)).last == .usage(Usage(inputTokens: 100, outputTokens: 10)))
    #expect(script.processes.count == 1)
    await agent.stop()
    #expect(await script.leftNothing())
}

@Test func codexWithoutIsolationIsNotUsed() async throws {
    let thread = CodexScript().thread
    let faulty = [
        CodexScript(thread: thread.replacing(#""isolatedDynamicTools":true,"#, with: "")),
        CodexScript(thread: thread.replacing("Tools\":true", with: "Tools\":false")),
        CodexScript(thread: thread.replacing("[]", with: #"["/a/AGENTS.md"]"#)),
        CodexScript(thread: thread.replacing("readOnly", with: "dangerFullAccess")),
        CodexScript(servers: #"{"data":[{"name":"other"}]}"#),
        CodexScript(servers: "{}"),
        CodexScript(turn: #"note item/started '{"item":{"type":"commandExecution"}}'"#),
        CodexScript(turn: #"note item/started '{"item":{"type":"webSearch"}}'"#),
        CodexScript(turn: #"note item/started '{"item":{"type":"somethingNew"}}'"#),
    ]
    for codex in faulty {
        let script = try ScriptedAgent(Codex(), codex.text)
        defer { script.remove() }
        let problem = await problem(script.agent().run(turn("Hello"), tools: FakeToolbox()))
        #expect(isUnexpected(problem, "Codex stopped"), "\(codex)")
        #expect(await script.leftNothing())
    }
}

@Test func codexFailuresAreNamed() async throws {
    func failed(_ info: String) -> CodexScript {
        CodexScript(
            turn:
                #"note turn/completed '{"turn":{"status":"failed","error":{"message":"","codexErrorInfo":\#(info)}}}'"#)
    }
    let cases: [(CodexScript, Problem)] = [
        (CodexScript(account: #"{"account":null,"requiresOpenaiAuth":true}"#), .notSignedIn(service: "Codex")),
        (failed(#""unauthorized""#), .notSignedIn(service: "Codex")),
        (failed(#""usageLimitExceeded""#), .usageLimit(service: "Codex")),
        (failed(#"{"httpConnectionFailed":{"httpStatusCode":null}}"#), .unavailable(service: "Codex")),
        (failed(#""modelNotFound""#), .unexpected(detail: "Codex: modelNotFound")),
    ]
    for (codex, expected) in cases {
        let script = try ScriptedAgent(Codex(), codex.text)
        defer { script.remove() }
        #expect(await problem(script.agent().run(turn("Hello"), tools: FakeToolbox())) == expected)
        #expect(await script.leftNothing())
    }
}

@Test func anAgentThatNeverGetsReadyIsEnded() async throws {
    let script = try ScriptedAgent(Codex(), "sleep 60")
    defer { script.remove() }
    let agent = script.agent(AgentHost.Limits(start: .milliseconds(300)))
    #expect(await problem(agent.run(turn("Hello"), tools: FakeToolbox())) == .unavailable(service: "Codex"))
    #expect(await script.leftNothing())
}

// MARK: ACP

private let ready = #"{"protocolVersion":1,"agentCapabilities":{"mcpCapabilities":{"http":true}}}"#

/// Antigravity as recorded. `ask` requests permission for a call and `gate` runs the agent's hook for it.
private func acp(_ turn: String, initialize: String = ready, session: String = #""result":{"sessionId":"s"}"#) -> String
{
    """
    answer() { say "{\\"jsonrpc\\":\\"2.0\\",\\"id\\":$1,\\"result\\":$2}"; }
    update() { say "{\\"method\\":\\"session/update\\",\\"params\\":{\\"update\\":$1}}"; }
    gate() { printf '{"toolCall":{"name":"%s","args":%s}}' "$1" "$2" | /bin/sh ../gate.sh; }
    ask() {
      say "{\\"id\\":\\"p\\",\\"method\\":\\"session/request_permission\\",\\"params\\":{\\"toolCall\\":{\\"title\\":\\"look\\",\\"name\\":\\"$1\\",\\"rawInput\\":$2},\\"options\\":[{\\"optionId\\":\\"yes\\",\\"kind\\":\\"allow_once\\"},{\\"optionId\\":\\"no\\",\\"kind\\":\\"reject_once\\"}]}}"
      hear; printf '%s\\n' "$line" >> "$out/permission"
    }
    hear; answer 1 '\(initialize)'
    hear; say '{"id":2,\(session)}'
    hear; answer 3 '{}'
    hear; answer 4 '{}'
    while hear; do
    n=$((n+1))
    \(turn)
    answer $((4+n)) '{"stopReason":"end_turn","usage":{"inputTokens":10,"cachedReadTokens":5,"outputTokens":2}}'
    done
    """
}

private let lookCall = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"look"}}"#
private let ownCall = #"{"ServerName":"gallium","ToolName":"look"}"#

@Test func antigravityActsOnlyThroughGalliumsTools() async throws {
    let script = try ScriptedAgent(
        ACPAgent.antigravity,
        acp(
            """
            printf '%s\\n' '{"method":"notifications/initialized"}' '\(lookCall)' | /bin/bash ../tools.sh > "$out/bridged"
            gate call_mcp_tool '\(ownCall)' > "$out/gate"
            ask call_mcp_tool '\(ownCall)'
            update '{"sessionUpdate":"tool_call_update","status":"completed","name":"call_mcp_tool","rawInput":\(ownCall)}'
            update '{"sessionUpdate":"tool_call_update","status":"failed","name":"run_command","rawInput":{}}'
            update '{"sessionUpdate":"agent_message_chunk","content":{"text":"Done."}}'
            """))
    defer { script.remove() }
    let agent = script.agent()
    let tools = FakeToolbox(result: ToolResult(.done, screen: screen))
    let answers = try await events(agent.run(turn("Look"), tools: tools))
    #expect(tools.calls == [.look])
    #expect(script.note("bridged").split(separator: "\n").count == 1)
    #expect(script.note("bridged").contains(pixel.data.base64EncodedString()))
    #expect(answers == [.text("Done."), .usage(Usage(inputTokens: 15, outputTokens: 2))])
    #expect(script.note("gate").contains(#""decision":"allow""#))
    #expect(script.note("permission").contains(#""optionId":"yes""#))

    let heard = script.note("heard").split(separator: "\n").compactMap { JSONValue(Data($0.utf8)) }
    // Antigravity saves the whole session, so it must not be told the secret.
    let match = try #require(script.note("environment").firstMatch(of: /GALLIUM_MCP_SECRET=([0-9a-f]{64})/))
    #expect(!script.note("heard").contains(match.1))
    #expect(!script.note("arguments").contains(match.1))
    #expect(
        heard.first { $0["method"]?.text == "session/prompt" }?["params"]?["prompt"]?.items?.first?["text"]?.text
            == "You are Gallium.\n\nLook")
    await agent.stop()
    #expect(await script.leftNothing())
}

@Test func anOpenLockEndsAntigravity() async throws {
    let gated = "gate call_mcp_tool '\(ownCall)' > /dev/null;"
    let cases = [
        // The hook did not run, so it protects nothing.
        ("ask call_mcp_tool '\(ownCall)'", "lock does not work"),
        // The title says "look", which must not help.
        ("\(gated) ask run_command '{\"CommandLine\":\"touch x\"}'", "tool of its own"),
        ("\(gated) ask call_mcp_tool '{\"ServerName\":\"other\",\"ToolName\":\"look\"}'", "tool of its own"),
        (
            "update '{\"sessionUpdate\":\"tool_call_update\",\"status\":\"completed\",\"name\":\"search_web\"}'",
            "tool of its own"
        ),
    ]
    for (action, reason) in cases {
        let script = try ScriptedAgent(ACPAgent.antigravity, acp(action))
        defer { script.remove() }
        let problem = await problem(script.agent().run(turn("Look"), tools: FakeToolbox()))
        #expect(isUnexpected(problem, reason), "\(action)")
        #expect(!script.note("permission").contains("yes"))
        #expect(await script.leftNothing())
    }
}

@Test func theHookAllowsTheSameAsGallium() async throws {
    let folder = try AgentFolder()
    defer { folder.remove() }
    let agent = ACPAgent.antigravity
    let arguments = try agent.arguments(folder)
    #expect(arguments.contains("--sandbox"))
    #expect(!agent.isLocked(folder))
    let hooks = try String(contentsOfFile: folder.path("home/config/hooks.json"), encoding: .utf8)
    #expect(hooks.contains(#""matcher":".*""#))

    let own = folder.path("home/antigravity-cli")
    let calls: [(String, [String: JSONValue], Bool)] = [
        ("call_mcp_tool", ["ServerName": .string("gallium"), "ToolName": .string("look")], true),
        ("call_mcp_tool", ["ServerName": .string("other"), "ToolName": .string("look")], false),
        ("call_mcp_tool", [:], false),
        ("mcp_gallium_look", [:], true),
        ("mcp_other_look", [:], false),
        ("read_file", ["Path": .string("\(own)/mcp/gallium/look.json")], true),
        ("read_file", ["Path": .string("\(own)/brain/1/media.png")], true),
        ("read_file", ["Path": .string("\(own)/brain/../../../agent.log")], false),
        ("read_file", ["Path": .string("/etc/passwd")], false),
        ("search_web", ["query": .string("x")], false),
        ("run_command", ["CommandLine": .string("'; echo call_mcp_tool")], false),
        ("", [:], false),
    ]
    for (name, input, expected) in calls {
        let call = JSONValue.object(["toolCall": .object(["name": .string(name), "args": .object(input)])])
        let process = try AgentProcess(
            AgentCommand(
                executable: URL(filePath: "/bin/sh"), arguments: [folder.path("gate.sh")], environment: [:],
                folder: folder.work))
        process.send(call.encoded)
        // The hook reads until the end of its input, which comes with a second process closing it in real life.
        var verdict = ""
        let input = JSONValue.object(input)
        process.closeInput()
        for await line in process.lines { verdict += String(decoding: line, as: UTF8.self) }
        #expect(verdict.contains(expected ? #""decision":"allow""# : #""decision":"deny""#), "\(name) \(input)")
        #expect(agent.isAllowed(.init(name: name, input: input), folder) == expected, "\(name) \(input)")
    }
    #expect(agent.isLocked(folder))
}

@Test func antigravityFailuresAreNamed() async throws {
    let cases: [(String, Problem)] = [
        (
            acp("", session: #""error":{"code":-32000,"message":"Authentication required"}"#),
            .notSignedIn(service: "Antigravity")
        ),
        (
            acp("", session: #""error":{"code":-32603,"message":"RESOURCE_EXHAUSTED"}"#),
            .usageLimit(service: "Antigravity")
        ),
        (
            acp("", initialize: #"{"protocolVersion":2}"#),
            .unexpected(detail: "Antigravity speaks another protocol version")
        ),
        (acp("answer 5 '{\"stopReason\":\"max_turn_requests\"}'"), .stuck),
    ]
    for (text, expected) in cases {
        let script = try ScriptedAgent(ACPAgent.antigravity, text)
        defer { script.remove() }
        #expect(await problem(script.agent().run(turn("Look"), tools: FakeToolbox())) == expected)
        #expect(await script.leftNothing())
    }
}

@Test func aFurtherAgentIsOneMoreEntry() async throws {
    let other = ACPAgent(
        provider: ModelProvider(id: "other", name: "Other", isAgent: true, dataUse: "To Other."),
        executableNames: ["other"], statusArguments: ["status"], mode: nil, arguments: { _ in ["acp"] },
        environment: ["OTHER_SHARE": "off"], isAllowed: { call, _ in call.name == "gallium_look" },
        isLocked: { _ in true })
    let script = try ScriptedAgent(
        other,
        acp("ask gallium_look '{}'").replacing("hear; answer 4 '{}'\n", with: "").replacing(
            "$((4+n))", with: "$((3+n))"))
    defer { script.remove() }
    let agent = script.agent()
    #expect(try await events(agent.run(turn("Look", model: "m"), tools: FakeToolbox())).count == 1)
    #expect(script.note("permission").contains("yes"))
    #expect(script.note("environment").contains("OTHER_SHARE=off"))
    await agent.stop()
}
