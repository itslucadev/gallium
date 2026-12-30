import Core
import Foundation
import Models
import Pilot
import Testing

@Test func replaysEventsThenFails() async throws {
    let pilot = FakeTaskPilot(events: [.acted(.look, ToolResult(.done)), .text("Hm")], problem: .stuck)
    let turn = Turn(conversation: UUID(), instructions: "", messages: [Message(.user, "Hi")])

    var events: [PilotEvent] = []
    await #expect(throws: Problem.stuck) {
        for try await event in pilot.run(turn, on: .api(FakeModelAPI(replies: []))) { events.append(event) }
    }
    #expect(events == [.acted(.look, ToolResult(.done)), .text("Hm")])
}

@Test func executorRecordsApprovedCalls() async throws {
    let executor = FakeActionExecutor()
    try await executor.perform(ApprovedCall(.press("cmd+n")), on: ScreenView())
    #expect(executor.performed == [.press("cmd+n")])
}
