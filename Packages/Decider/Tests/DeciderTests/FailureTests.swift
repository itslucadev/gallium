import Core
import Decider
import Foundation
import Synchronization
import Testing

@testable import DeciderLive

private let archive = ToolCall.click(.element("e2"), .single)
private let openSafari = DecisionRequest("open Safari", origin: .hotkey, screen: mailWindow)

private func quick(repeatAfter: Duration, giveUpAfter: Duration) -> DecisionRules {
    var rules = DecisionRules()
    rules.repeatAfter = repeatAfter
    rules.giveUpAfter = giveUpAfter
    return rules
}

private let unusableReplies: [String] = [
    "", "not json", "[]", "{}", #"{"model":"typesafe/jev-1.16","answers":{}}"#,
    String(decoding: Answers().with(["risky": 1.5]).data, as: UTF8.self),
    String(decoding: Answers().with(["risky": -0.1]).data, as: UTF8.self),
    String(decoding: Answers().with([:], ["app": ("Unknown App", 1)]).data, as: UTF8.self),
    String(decoding: Answers().with([:], ["action": ("format_disk", 1)]).data, as: UTF8.self),
    String(decoding: Answers(model: "typesafe/jev-1.17").data, as: UTF8.self),
    String(decoding: Answers(model: "typesafe/jev-1.160").data, as: UTF8.self),
    {
        var answers = Answers()
        answers.yesNo["risky"] = nil
        return String(decoding: answers.data, as: UTF8.self)
    }(),
]

@Suite struct FailureTests {
    @Test func aMissingKeySendsNothing() async throws {
        for key in [{ nil }, { "" }] as [@Sendable () throws -> String?] {
            let transport = StubTransport(Answers())
            let model = makeModel(transport, key: key)
            await model.prepare()
            let decision = try await model.decide(openSafari)
            #expect(decision == Decision(.act(.openApp("com.apple.Safari")), source: .phrases, gap: .noKey))
            await #expect(throws: Problem.notSignedIn(service: "OpenRouter")) {
                try await model.risk(of: archive, on: mailWindow)
            }
            #expect(transport.requests.isEmpty)
        }
    }

    /// Free speech is ignored then, and only the gap says why.
    @Test func ignoredSpeechSaysWhyNobodyJudgedIt() async throws {
        let speech = DecisionRequest("open Safari", origin: .speech)
        let withoutKey = makeModel(StubTransport(Answers()), key: { nil })
        #expect(try await withoutKey.decide(speech) == .undecided(.speech, gap: .noKey))
        let offline = makeModel(StubTransport { _ in throw URLError(.notConnectedToInternet) })
        #expect(try await offline.decide(speech) == .undecided(.speech, gap: .unreachable))
    }

    @Test func anUnreadableKeyIsNotAMissingOne() async throws {
        struct Locked: Error {}
        let transport = StubTransport(Answers())
        let model = makeModel(transport, key: { throw Locked() })
        await model.prepare()
        #expect(try await model.decide(openSafari).source == .phrases)
        await #expect(throws: Problem.unexpected(detail: "key not readable")) {
            try await model.risk(of: archive, on: mailWindow)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func aSlowRequestIsSentAgainAndTheFirstAnswerCounts() async throws {
        let transport = StubTransport { number in
            if number == 1 { return try await StubTransport.never() }
            return (Answers().data, 200)
        }
        let steps = Mutex<[StepTiming]>([])
        let rules = quick(repeatAfter: .milliseconds(10), giveUpAfter: .seconds(300))
        let model = makeModel(transport, rules: rules, report: { step in steps.withLock { $0.append(step) } })
        #expect(try await model.decide(openSafari).source == .model)
        #expect(transport.requests.count == 2)
        #expect(transport.requests[0].httpBody == transport.requests[1].httpBody)
        let asked = try #require(steps.withLock { $0.last })
        #expect(asked.step == .ask)
        #expect(asked.attempts == 2)
        #expect(asked.outcome == .answered)
    }

    /// After sleep or a change of network, everything sent over the old connection is lost without an error.
    @Test(.timeLimit(.minutes(1))) func aDeadConnectionCostsNoAnswerAndIsLeftForGood() async throws {
        let fresh = StubTransport(Answers())
        let dead = StubTransport(next: fresh) { _ in try await StubTransport.never() }
        let model = makeModel(dead, rules: quick(repeatAfter: .milliseconds(10), giveUpAfter: .seconds(20)))
        #expect(try await model.decide(openSafari).source == .model)
        #expect(dead.requests.count == 1)
        #expect(fresh.requests.count == 1)

        #expect(try await model.decide(openSafari).source == .model)
        #expect(dead.requests.count == 1)
        #expect(fresh.requests.count == 2)
    }

    @Test func aConnectionThatIsOnlySlowIsKept() async throws {
        let isRepeated = AsyncStream.makeStream(of: Void.self)
        let silent = StubTransport { _ in
            isRepeated.continuation.yield()
            return try await StubTransport.never()
        }
        let slow = StubTransport(next: silent) { number in
            if number == 1 { for await _ in isRepeated.stream { break } }
            return (Answers().data, 200)
        }
        let model = makeModel(slow, rules: quick(repeatAfter: .milliseconds(10), giveUpAfter: .seconds(300)))
        #expect(try await model.decide(openSafari).source == .model)
        #expect(try await model.kind(of: "hello", context: []).answer == .task)
        #expect(slow.requests.count == 2)
    }

    /// Far away, a new connection is not open before the question gives up. The next question must find it.
    @Test(.timeLimit(.minutes(1))) func aConnectionThatOpensTooLateServesTheNextQuestion() async throws {
        let isOpen = AsyncStream.makeStream(of: Void.self)
        let fresh = StubTransport { number in
            if number == 1 { return try await StubTransport.never() }
            if number == 2 { isOpen.continuation.yield() }
            return (Answers().data, 200)
        }
        let dead = StubTransport(next: fresh) { _ in try await StubTransport.never() }
        let model = makeModel(dead, rules: quick(repeatAfter: .milliseconds(10), giveUpAfter: .milliseconds(300)))
        #expect(try await model.decide(openSafari).source == .phrases)
        for await _ in isOpen.stream { break }
        let opening = try #require(fresh.requests.last)
        #expect(opening.httpBody == nil, "nothing of the request goes out again")
        #expect(try await model.decide(openSafari).source == .model)
    }

    @Test func aFailedFirstTryStillWaitsForTheSecond() async throws {
        let isSecondSent = AsyncStream.makeStream(of: Void.self)
        let transport = StubTransport { number in
            if number == 1 {
                for await _ in isSecondSent.stream { break }
                return (Data(), 503)
            }
            isSecondSent.continuation.yield()
            try await Task.sleep(for: .milliseconds(50))
            return (Answers().data, 200)
        }
        let rules = quick(repeatAfter: .milliseconds(10), giveUpAfter: .seconds(300))
        #expect(try await makeModel(transport, rules: rules).decide(openSafari).source == .model)
    }

    @Test func givesUpInTimeAndNeverCallsItHarmless() async throws {
        let rules = quick(repeatAfter: .milliseconds(10), giveUpAfter: .milliseconds(40))
        let model = makeModel(StubTransport { _ in try await StubTransport.never() }, rules: rules)
        let start = ContinuousClock.now
        #expect(try await model.decide(openSafari).source == .phrases)
        #expect(ContinuousClock.now - start < .seconds(60))
        await #expect(throws: Problem.unavailable(service: "OpenRouter")) {
            try await model.risk(of: archive, on: mailWindow)
        }
        await #expect(throws: Problem.unavailable(service: "OpenRouter")) {
            try await model.didWork(archive, before: mailWindow, after: mailWindow)
        }
    }

    @Test(arguments: [400, 404, 408, 429, 500, 503, 529, 302])
    func aFailingServiceIsSkippedForThisRequestOnly(status: Int) async throws {
        let transport = StubTransport { number in number == 1 ? (Data(), status) : (Answers().data, 200) }
        let model = makeModel(transport)
        let first = try await model.decide(openSafari)
        #expect(first.source == .phrases)
        #expect(first.notice == nil)
        #expect(first.gap == .unreachable)
        let second = try await model.decide(openSafari)
        #expect(second.source == .model)
        #expect(second.gap == nil)
    }

    @Test(arguments: [
        (401, Problem.invalidKey(service: "OpenRouter")), (402, .usageLimit(service: "OpenRouter")),
        (403, .usageLimit(service: "OpenRouter")),
    ])
    func aUselessKeySwitchesTheModelOffAndIsToldOnce(status: Int, problem: Problem) async throws {
        let key = Mutex("old")
        let transport = StubTransport { number in number == 1 ? (Data(), status) : (Answers().data, 200) }
        let model = makeModel(transport, key: { key.withLock { $0 } })
        let first = try await model.decide(openSafari)
        #expect(first.route == .act(.openApp("com.apple.Safari")))
        #expect(first.notice == problem)
        #expect(first.gap == nil, "the notice says it")
        #expect(try await model.decide(openSafari).notice == nil)
        await #expect(throws: problem) { try await model.risk(of: archive, on: mailWindow) }
        await model.prepare()
        #expect(transport.requests.count == 1)

        key.withLock { $0 = "new" }
        #expect(try await model.decide(openSafari).source == .model)
    }

    @Test func offlineIsReportedAsSuch() async throws {
        let model = makeModel(StubTransport { _ in throw URLError(.notConnectedToInternet) })
        let decision = try await model.decide(openSafari)
        #expect(decision.source == .phrases)
        #expect(decision.gap == .unreachable)
        await #expect(throws: Problem.offline) { try await model.kind(of: "hello", context: []) }
    }

    @Test(arguments: unusableReplies)
    func aMalformedReplyCountsAsNone(reply: String) async throws {
        let model = makeModel(StubTransport { _ in (Data(reply.utf8), 200) })
        let decision = try await model.decide(openSafari)
        #expect(decision.source == .phrases)
        #expect(decision.judgements == nil)
    }

    @Test func malformedRiskIsNotHarmless() async throws {
        let missingKind = Answers().with([:], ["kind": ("nothing", 1)])
        await #expect(throws: Problem.unavailable(service: "OpenRouter")) {
            try await makeModel(StubTransport(missingKind)).risk(of: archive, on: mailWindow)
        }
    }

    @Test func cancellingEndsWithoutADecision() async throws {
        let isAsked = AsyncStream.makeStream(of: Void.self)
        let model = makeModel(
            StubTransport { _ in
                isAsked.continuation.yield()
                return try await StubTransport.never()
            })
        let task = Task { try await model.decide(openSafari) }
        for await _ in isAsked.stream { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Suite struct FallbackTests {
    private func fallback(
        _ text: String, origin: RequestOrigin = .hotkey, screen: ScreenView? = mailWindow
    ) async throws -> Decision.Route {
        try await makeModel(StubTransport { _ in (Data(), 503) }).decide(
            DecisionRequest(text, origin: origin, screen: screen)
        ).route
    }

    @Test func actsOnlyWhenTheRequestWasMadeOnPurpose() async throws {
        #expect(try await fallback("open Safari", origin: .speech) == .ignore)
        for origin in [RequestOrigin.reply, .hotkey, .typed] {
            #expect(try await fallback("open Safari", origin: origin) == .act(.openApp("com.apple.Safari")))
        }
    }

    @Test(
        arguments: [
            ("Open Safari.", ToolCall.openApp("com.apple.Safari")),
            ("Please open the calendar", .openApp("com.apple.iCal")),
            ("Schließ Safari", .quitApp("com.apple.Safari")),
            ("Kannst du Safari schließen?", .quitApp("com.apple.Safari")),
            ("quit Mail", .quitApp("com.apple.mail")), ("mach bitte alles zu", nil), ("close the account", nil),
            ("launch Mail please", .openApp("com.apple.mail")), ("Öffne bitte Safari", .openApp("com.apple.Safari")),
            ("Bitte öffne den Kalender!", .openApp("com.apple.iCal")),
            ("Mach Safari auf", .openApp("com.apple.Safari")),
            ("starte Mail", .openApp("com.apple.mail")), ("scroll down", .scroll(.down, at: nil)),
            ("Scroll nach unten, bitte.", .scroll(.down, at: nil)), ("scroll up", .scroll(.up, at: nil)),
            ("nach oben scrollen", .scroll(.up, at: nil)), ("open Safari and look up trains", nil), ("open", nil),
            ("open Photoshop", nil), ("do not open Safari", nil), ("scroll down and click delete", nil),
            ("mach auf", nil),
        ] as [(String, ToolCall?)])
    func understandsWholeSentencesOnly(text: String, call: ToolCall?) async throws {
        #expect(try await fallback(text) == call.map { .act($0) } ?? .mainModel)
    }

    @Test(arguments: ["click archive", "Click on Archive.", "press archive", "klick auf Archive", "drücke auf Archive"])
    func clicksOnlyAfterAYes(text: String) async throws {
        #expect(try await fallback(text) == .askFirst(archive))
    }

    @Test func aNameMustFitExactlyOneControl() async throws {
        let twice = ScreenView(elements: [element("a", "Archive"), element("b", "Archive")])
        #expect(try await fallback("click archive", screen: twice) == .mainModel)
        #expect(try await fallback("click arch") == .mainModel)
        #expect(try await fallback("click account password") == .mainModel)
        #expect(try await fallback("click archive", screen: nil) == .mainModel)
    }
}
