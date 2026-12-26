import Core
import Foundation
import Models
import Testing

private let turn = Turn(conversation: UUID(), instructions: "", messages: [Message(.user, "Open Safari")])

@Test func agentActsOnlyThroughTheToolbox() async throws {
    let tools = FakeToolbox()
    let agent = FakeInstalledAgent(calls: [.openApp("Safari")], answer: "Done.")

    var events: [AgentEvent] = []
    for try await event in agent.run(turn, tools: tools) { events.append(event) }
    #expect(tools.calls == [.openApp("Safari")])
    #expect(events == [.text("Done.")])
}

@Test func apiReportsItsProblemAfterWhatItAlreadySent() async throws {
    let api = FakeModelAPI(replies: [[.text("Op")]], problem: .offline)

    var events: [ModelEvent] = []
    await #expect(throws: Problem.offline) {
        for try await event in api.reply(to: turn, tools: ToolDefinition.all) { events.append(event) }
    }
    #expect(events == [.text("Op")])
    #expect(api.turns == [turn])
}
