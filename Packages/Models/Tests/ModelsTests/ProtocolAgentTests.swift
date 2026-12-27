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
        CodexScript(turn: #"note item/completed '{"item":{"type":"commandExecution"}}'"#),
        CodexScript(thread: thread.replacing(#""instructionSources":[],"#, with: "")),
        CodexScript(turn: #"say '{"id":"x","method":"item/commandExecution/requestApproval","params":{}}'; hear"#),
        CodexScript(turn: #"say '{"id":"x","method":"item/fileChange/requestApproval","params":{}}'; hear"#),
        CodexScript(turn: #"say '{"id":"x","method":"item/permissions/requestApproval","params":{}}'; hear"#),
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

/// Antigravity as recorded. `gate` runs the agent's hook for a call, `ask` requests permission and `update` reports
/// about it; all take the call's id, its tool and its input. `loads` is whether the agent starts its hooks.
private func acp(
    _ turn: String, initialize: String = ready, session: String = #""result":{"sessionId":"s"}"#, loads: Bool = true
) -> String {
    """
    answer() { say "{\\"jsonrpc\\":\\"2.0\\",\\"id\\":$1,\\"result\\":$2}"; }
    note() { say "{\\"method\\":\\"session/update\\",\\"params\\":{\\"update\\":$1}}"; }
    gate() { printf '{"toolCall":{"id":"%s","name":"%s","args":%s}}' "$1" "$2" "$3" | /bin/sh ../gate.sh decide >> "$out/gate"; }
    update() { note "{\\"sessionUpdate\\":\\"tool_call_update\\",\\"status\\":\\"$1\\",\\"toolCallId\\":\\"$2\\",\\"name\\":\\"$3\\",\\"rawInput\\":$4}"; }
    ask() {
      say "{\\"id\\":\\"p\\",\\"method\\":\\"session/request_permission\\",\\"params\\":{\\"toolCall\\":{\\"title\\":\\"look\\",\\"toolCallId\\":\\"$1\\",\\"name\\":\\"$2\\",\\"rawInput\\":$3},\\"options\\":[{\\"optionId\\":\\"yes\\",\\"kind\\":\\"allow_once\\"},{\\"optionId\\":\\"no\\",\\"kind\\":\\"reject_once\\"}]}}"
      hear; printf '%s\\n' "$line" >> "$out/permission"
    }
    hear; answer 1 '\(initialize)'
    hear; say '{"id":2,\(session)}'
    hear; answer 3 '{}'
    hear; answer 4 '{}'
    while hear; do
    n=$((n+1))
    \(loads ? "[ -f ../gate.sh ] && /bin/sh ../gate.sh loaded < /dev/null > /dev/null" : "")
    \(turn)
    answer $((4+n)) '{"stopReason":"end_turn","usage":{"inputTokens":10,"cachedReadTokens":5,"outputTokens":2}}'
    done
    """
}

private let lookCall = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"look"}}"#
private let ownCall = #"call_mcp_tool '{"ServerName":"gallium","ToolName":"look"}'"#

@Test func antigravityActsOnlyThroughGalliumsTools() async throws {
    let script = try ScriptedAgent(
        ACPAgent.antigravity,
        acp(
            """
            update in_progress c1 \(ownCall)
            gate c1 \(ownCall)
            update pending c1 \(ownCall)
            ask c1 \(ownCall)
            printf '%s\\n' '{"method":"notifications/initialized"}' '\(lookCall)' | /bin/bash ../tools.sh > "$out/bridged"
            update completed c1 \(ownCall)
            gate c2 run_command '{}'
            update failed c2 run_command '{}'
            note '{"sessionUpdate":"agent_message_chunk","content":{"text":"Done."}}'
            """))
    defer { script.remove() }
    let agent = script.agent()
    let tools = FakeToolbox(result: ToolResult(.done, screen: screen))
    let answers = try await events(agent.run(turn("Look"), tools: tools))
    #expect(tools.calls == [.look])
    #expect(script.note("bridged").split(separator: "\n").count == 1)
    #expect(script.note("bridged").contains(pixel.data.base64EncodedString()))
    #expect(answers == [.text("Done."), .usage(Usage(inputTokens: 15, outputTokens: 2))])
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

/// Every script would go on for a minute, so the session has to end at once and not with the turn.
@Test(
    .serialized,
    arguments: [
        // A foreign call without a recorded denial, in every state.
        ("update pending c search_web '{}'", "tool of its own"),
        ("update in_progress c search_web '{}'", "tool of its own"),
        ("update completed c search_web '{}'", "tool of its own"),
        ("update failed c search_web '{}'", "tool of its own"),
        // The denial of another call, or of another tool, does not count.
        ("gate c1 search_web '{}'; update in_progress c2 search_web '{}'", "tool of its own"),
        ("gate c search_web '{}'; update in_progress c run_command '{}'", "tool of its own"),
        // Denied, but it ran.
        ("gate c search_web '{}'; update completed c search_web '{}'", "tool of its own"),
        ("note '{\"sessionUpdate\":\"tool_call\",\"status\":\"pending\"}'", "did not say which tool"),
        // The title says "look", which must not help.
        ("gate c run_command '{}'; ask c run_command '{}'", "tool of its own"),
        ("ask c call_mcp_tool '{\"ServerName\":\"other\",\"ToolName\":\"look\"}'", "tool of its own"),
        // The hook did not decide about exactly this call.
        ("ask c \(ownCall)", "lock did not decide"),
        ("update completed c \(ownCall)", "lock did not decide"),
        ("gate c1 \(ownCall); ask c1 \(ownCall); ask c2 \(ownCall)", "lock did not decide"),
        ("gate c \(ownCall); ask c \(ownCall); ask c \(ownCall)", "lock did not decide"),
        ("gate c search_web '{}'; ask c \(ownCall)", "lock did not decide"),
    ])
func anOpenLockEndsAntigravity(action: String, reason: String) async throws {
    let script = try ScriptedAgent(ACPAgent.antigravity, acp("\(action); sleep 60"))
    defer { script.remove() }
    let started = ContinuousClock.now
    let problem = await problem(script.agent().run(turn("Look"), tools: FakeToolbox()))
    #expect(isUnexpected(problem, reason))
    #expect(started.duration(to: .now) < .seconds(30))
    let granted = script.note("permission").components(separatedBy: #""yes""#).count - 1
    #expect(granted == (action.components(separatedBy: "ask").count > 2 ? 1 : 0))
    #expect(await script.leftNothing())
}

@Test func antigravityWithoutItsHooksIsEnded() async throws {
    let script = try ScriptedAgent(
        ACPAgent.antigravity, acp("gate c \(ownCall); update in_progress c \(ownCall); sleep 60", loads: false))
    defer { script.remove() }
    let tools = FakeToolbox()
    #expect(isUnexpected(await problem(script.agent().run(turn("Look"), tools: tools)), "lock was not loaded"))
    #expect(tools.calls.isEmpty)
    #expect(await script.leftNothing())
}

@Test func toolsWaitForTheProofOfTheLock() async throws {
    // Calls the tool server without having asked.
    let call = "echo x > \"$out/called\"; printf '%s\\n' '\(lookCall)' | /bin/bash ../tools.sh"
    let script = try ScriptedAgent(ACPAgent.antigravity, acp(call))
    defer { script.remove() }
    let agent = script.agent()
    let tools = FakeToolbox()
    let stream = agent.run(turn("Look"), tools: tools)
    #expect(await eventually { !script.note("called").isEmpty })
    try await Task.sleep(for: .milliseconds(500))
    #expect(tools.calls.isEmpty)
    await agent.stop()
    _ = await problem(stream)
    #expect(tools.calls.isEmpty)
    #expect(await script.leftNothing())
}

@Test func theHookIsTestedBeforeUse() async throws {
    let folder = try AgentFolder()
    defer { folder.remove() }
    let lock = try #require(ACPAgent.antigravity.lock)
    _ = try ACPAgent.antigravity.arguments(folder)
    try await lock.test(folder)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path("verdicts")) == [".keep"])
    #expect(!lock.isLoaded(folder))
    for broken in ["exit 1", "echo '{\"decision\":\"allow\"}'", "echo '{\"decision\":\"deny\"}'"] {
        try folder.write(broken, to: "gate.sh")
        await #expect(throws: Problem.self) { try await lock.test(folder) }
    }
}

@Test func antigravityHasNoToolsOfItsOwn() throws {
    let folder = try AgentFolder()
    defer { folder.remove() }
    let arguments = try ACPAgent.antigravity.arguments(folder)
    #expect(arguments.contains("--sandbox"))
    let agent = try #require(arguments.firstIndex(of: "--agent"))
    #expect(arguments[agent + 1] == "gallium")
    func written(_ path: String) throws -> String {
        try String(contentsOfFile: folder.path("home/\(path)"), encoding: .utf8)
    }
    #expect(try written("config/agents/gallium.md").contains("\ntools: [read_file]\n"))
    #expect(try written("config/hooks.json").contains(#""matcher":".*""#))
    let settings = try #require(JSONValue(Data(try written("antigravity-cli/settings.json").utf8)))
    #expect(settings["permissions"]?["deny"]?.items?.contains(.string("command(*)")) == true)
}

@Test func theHookAllowsTheSameAsGallium() async throws {
    let folder = try AgentFolder()
    defer { folder.remove() }
    let agent = ACPAgent.antigravity
    let lock = try #require(agent.lock)
    _ = try agent.arguments(folder)

    let own = folder.path("home/antigravity-cli")
    let calls: [(String, [String: JSONValue], Bool)] = [
        ("call_mcp_tool", ["ServerName": .string("gallium"), "ToolName": .string("look")], true),
        ("call_mcp_tool", ["ServerName": .string("gallium"), "ToolName": .string("other")], false),
        ("call_mcp_tool", ["ServerName": .string("other"), "ToolName": .string("look")], false),
        ("call_mcp_tool", [:], false),
        ("mcp_gallium_look", [:], true),
        ("mcp_gallium_other", [:], false),
        ("mcp_other_look", [:], false),
        ("read_file", ["Path": .string("\(own)/mcp/gallium/look.json")], true),
        ("read_file", ["Path": .string("\(own)/brain/1/media.png")], true),
        ("read_file", ["Path": .string("\(own)/brain/../../../agent.log")], false),
        ("read_file", ["Path": .string("/etc/passwd")], false),
        ("search_web", ["query": .string("x")], false),
        ("run_command", ["CommandLine": .string("'; echo call_mcp_tool")], false),
    ]
    func decide(_ id: String, _ name: String, _ input: JSONValue) async -> String? {
        let call = JSONValue.object(["id": .string(id), "name": .string(name), "args": input])
        return await ACPAgent.decide(.object(["toolCall": call]), folder)?["decision"]?.text
    }
    for (number, (name, input, expected)) in calls.enumerated() {
        let input = JSONValue.object(input)
        #expect(await decide("call_\(number)", name, input) == (expected ? "allow" : "deny"), "\(name) \(input)")
        #expect(agent.isAllowed(.init(name: name, input: input), folder) == expected, "\(name) \(input)")
        #expect(lock.take("call_\(number)", folder) == .init(isAllowed: expected, name: name))
        // The proof is used up.
        #expect(lock.take("call_\(number)", folder) == nil)
    }
    // Without a usable id there is no proof, so nothing is allowed.
    for id in ["", "../../x", "a b", ".keep"] {
        #expect(await decide(id, "mcp_gallium_look", .object([:])) == "deny")
        #expect(lock.take(id, folder) == nil)
    }
    #expect(await decide("empty", "", .object([:])) == "deny")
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
        executableNames: ["other"], statusArguments: ["status"], modelArguments: [], planMark: "plan", mode: nil,
        arguments: { _ in ["acp"] },
        environment: ["OTHER_SHARE": "off"], isAllowed: { call, _ in call.name == "gallium_look" },
        lock: nil)
    let script = try ScriptedAgent(
        other,
        acp("ask c gallium_look '{}'; update completed c gallium_look '{}'").replacing(
            "hear; answer 4 '{}'\n", with: ""
        ).replacing(
            "$((4+n))", with: "$((3+n))"))
    defer { script.remove() }
    let agent = script.agent()
    #expect(try await events(agent.run(turn("Look", model: "m"), tools: FakeToolbox())).count == 1)
    #expect(script.note("permission").contains("yes"))
    #expect(script.note("environment").contains("OTHER_SHARE=off"))
    await agent.stop()
}
