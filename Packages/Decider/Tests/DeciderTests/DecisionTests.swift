import Core
import Decider
import Testing

private let harmless = Judgement<Core.Confirmation.Kind?>(nil, confidence: 0.99)
private let deletes = Judgement<Core.Confirmation.Kind?>(.delete, confidence: 0.9)

@Suite struct TightenedVerdictTests {
    @Test func aHarmlessJudgementNeverLoosensTheOfflineRules() {
        let confirm = Verdict.confirm(Core.Confirmation(kind: .send, target: "Send"))
        #expect(confirm.tightened(by: harmless, target: "Send", app: nil) == confirm)
        #expect(Verdict.deny(.password).tightened(by: harmless, target: "Password", app: nil) == .deny(.password))
        #expect(Verdict.deny(.password).tightened(by: deletes, target: "Password", app: nil) == .deny(.password))
    }

    @Test func onlyAHarmlessAnswerKeepsAnAllowedAction() throws {
        #expect(Verdict.allow.tightened(by: harmless, target: "Archive", app: nil) == .allow)
        #expect(try kind(of: Verdict.allow.tightened(by: deletes, target: "Clear", app: "a")) == .delete)
        #expect(try kind(of: Verdict.allow.tightened(by: nil, target: "Clear", app: "a")) == .other)
    }

    private func kind(of verdict: Verdict) throws -> Core.Confirmation.Kind {
        guard case .confirm(let confirmation) = verdict else { throw Problem.stuck }
        #expect(confirmation.target == "Clear")
        #expect(confirmation.app == "a")
        return confirmation.kind
    }
}

@Test(arguments: RequestOrigin.allCases)
func withoutADecisionOnlyUnaskedSpeechIsIgnored(origin: RequestOrigin) async throws {
    let decision = try await FakeDecisionModel().decide(DecisionRequest("open Safari", origin: origin))
    #expect(decision.route == (origin == .speech ? .ignore : .mainModel))
    #expect(decision.judgements == nil)
}
