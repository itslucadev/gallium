import Core
import Decider
import Foundation
import LocalModel
import Testing

@testable import DeciderLive

private let window = ScreenView(
    frontApp: "com.apple.mail",
    elements: [element("e1", "Reply"), element("e2", "Subject: private words", role: "AXTextField")], cursor: "e2")
private let clickField = ToolCall.click(.element("e2"), .single)

/// The decision model needs the main model for these.
private let several = Answers().with(["simple": 0.1], ["action": ("other", 0.9)])

@Suite struct LocalStepTests {
    private let local = FakeLocalModel([
        "click the Subject field": StepAnswer("click 002", probability: 0.95),
        "type hello": StepAnswer("type hello", probability: 0.95),
    ])

    private func decide(
        _ answers: Answers, _ text: String = "click the subject line", origin: RequestOrigin = .speech
    ) async throws -> Decision {
        try await makeModel(StubTransport(answers), local: local)
            .decide(DecisionRequest(text, origin: origin, screen: window))
    }

    @Test func doesAStepThatBothModelsAgreeTo() async throws {
        let decision = try await decide(several)
        #expect(decision.route == .act(clickField))
        #expect(decision.source == .localModel)
        #expect(decision.judgements?.isRisky.answer == false)
        #expect(try await decide(several, "type hello").route == .act(.type("hello", into: .element("e2"))))
    }

    @Test func neverActsAgainstTheJudgement() async throws {
        #expect(try await decide(several.with(["for_me": 0])).route == .ignore)
        #expect(try await decide(several.with(["other_assistant": 1])).route == .ignore)
        #expect(try await decide(several.with(["task": 0])).route == .chat)
        #expect(try await decide(several.with(["risky": 0.9])).route == .askFirst(nil))
        #expect(try await decide(several.with(["exactly": 0.7])).route == .mainModel)
        let another = several.with([:], ["action": ("click", 0.95), "target": ("e1", 0.95)])
        #expect(try await decide(another).route == .mainModel)
        let app = several.with([:], ["action": ("open_app", 0.95)])
        #expect(try await decide(app).route == .mainModel)
        // It is sure that an app is meant, only not which one.
        #expect(try await decide(app.with([:], ["app": ("Safari", 0.3)])).route == .mainModel)
    }

    @Test func onlyRequestsForGalliumKeepItInMemory() async throws {
        _ = try await decide(several.with(["for_me": 0]))
        #expect(local.needs == 0)
        _ = try await decide(several)
        while local.needs == 0 { await Task.yield() }
    }

    /// It does not know their names.
    @Test func anotherFieldIsNoContradiction() async throws {
        let screen = ScreenView(elements: window.elements + [element("e3", "Search", role: "AXTextField")])
        let answers = several.with([:], ["action": ("click", 0.95), "target": ("e3", 0.95)]).with(["simple": 0.1])
        let decision = try await makeModel(StubTransport(answers), local: local)
            .decide(DecisionRequest("click the subject line", origin: .speech, screen: screen))
        #expect(decision.route == .act(clickField))
    }

    /// The decision model knows only the plain click and takes it for the others as well.
    @Test func anotherKindOfClickIsNotReplacedByAPlainOne() async throws {
        let plain = Answers.clicking("e1")
        for text in ["Doppelklick auf Reply", "right click reply"] {
            #expect(try await decide(plain, text).route == .mainModel)
            #expect(try await decide(plain.with(["risky": 0.9]), text).route == .askFirst(nil))
        }
        #expect(try await decide(plain, "click the right reply").route == .act(.click(.element("e1"), .single)))
    }

    @Test func aGermanStepNeedsMoreAgreement() async throws {
        let local = FakeLocalModel(["click the Subject field": StepAnswer("click 002", probability: 0.95)])
        for (text, isDone) in [("click the subject line", true), ("klick auf die Subject Zeile", false)] {
            let model = makeModel(StubTransport(several.with(["exactly": 0.85])), local: local)
            let decision = try await model.decide(DecisionRequest(text, origin: .speech, screen: window))
            #expect((decision.route == .act(clickField)) == isDone, "\(text)")
        }
    }

    @Test(arguments: RequestOrigin.allCases)
    func doesNothingWithoutTheDecisionModel(origin: RequestOrigin) async throws {
        let model = makeModel(StubTransport { _ in (Data(), 500) }, local: local)
        let decision = try await model.decide(
            DecisionRequest("click the subject line", origin: origin, screen: window))
        #expect(decision.route == (origin == .speech ? .ignore : .mainModel))
    }

    @Test func needsAnAnswerToTheSecondQuestion() async throws {
        let transport = StubTransport { number in
            if number == 1 { return (several.data, 200) }
            return (Data(), 500)
        }
        // The judgement comes first or second, but one of the two is missing either way.
        let decision = try await makeModel(transport, local: local)
            .decide(DecisionRequest("click the subject line", origin: .hotkey, screen: window))
        #expect(decision.route == .mainModel)
    }

    @Test func isNotWaitedForWhenTheCheckIsSlow() async throws {
        var rules = patientRules
        rules.waitForStep = .milliseconds(20)
        // Everything about the step stays without an answer.
        let transport = StubTransport { number in
            if number == 1 { return (several.data, 200) }
            return try await StubTransport.never()
        }
        let slow = SlowStepModel()
        let decision = try await makeModel(transport, rules: rules, local: slow)
            .decide(DecisionRequest("click the subject line", origin: .speech, screen: window))
        #expect(decision.route == .mainModel)
        #expect(decision.source == .model)
    }

    @Test func theSecondQuestionDoesNotTellWhatIsInTheField() async throws {
        let transport = StubTransport(several)
        _ = try await makeModel(transport, local: local)
            .decide(DecisionRequest("click the subject line", origin: .speech, screen: window))
        #expect(transport.requests.count == 2)
        for request in transport.requests {
            #expect(!String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("private words"))
        }
    }

    @Test func readsTheScreenInAdvance() async {
        await makeModel(StubTransport(several), local: local).prepare(for: window)
        #expect(local.lists == [["button Reply", "field Subject"]])
    }

    @Test func seesForItselfWhetherAFieldWasUsed() async throws {
        // It has no answers, so that a question would fail.
        let model = makeModel(StubTransport { _ in (Data(), 500) })
        func after(_ label: String, cursor: String?) -> ScreenView {
            ScreenView(elements: [element("e2", label, role: "AXTextField")], cursor: cursor)
        }
        let typing = ToolCall.type("hello", into: .element("e2"))
        #expect(try await model.didWork(clickField, before: window, after: after("Subject", cursor: "e2")).answer)
        #expect(try await model.didWork(typing, before: window, after: after("Subject: hello", cursor: nil)).answer)
        await #expect(throws: Problem.self) {
            try await model.didWork(clickField, before: window, after: after("Subject", cursor: nil))
        }
        await #expect(throws: Problem.self) {
            try await model.didWork(typing, before: window, after: after("Subject", cursor: "e2"))
        }
    }
}

/// Answers only when nobody waits any more.
private struct SlowStepModel: StepModel {
    func read(_ list: [String]) async {}
    func wasNeeded() async {}
    func answer(_ request: String, on list: [String]) async -> StepAnswer? {
        try? await Task.sleep(for: .seconds(600))
        return nil
    }
}
