import Core
import Decider
import Testing

@Test func answersWithConfidenceAndFailsWhenMissing() async throws {
    var decider = FakeDecisionModel()
    decider.kind = Judgement(.task, confidence: 0.9)

    let kind = try await decider.kind(of: "Open Safari", context: [])
    #expect(kind == Judgement(.task, confidence: 0.9))
    await #expect(throws: Problem.unavailable(service: "fake")) {
        try await decider.risk(of: .look, on: ScreenView())
    }
}
