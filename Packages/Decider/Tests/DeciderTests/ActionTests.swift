import Core
import CoreGraphics
import Decider
import Foundation
import Synchronization
import Testing

@testable import DeciderLive

private let archive = ToolCall.click(.element("e2"), .single)

@Suite struct RiskTests {
    @Test func theThresholdIsStrict() async throws {
        let safe = makeModel(StubTransport(Answers().with(["risky": 0.2])))
        #expect(try await safe.risk(of: archive, on: mailWindow) == Judgement(nil, confidence: 0.8))
        let risky = makeModel(StubTransport(Answers().with(["risky": 0.51], ["kind": ("delete", 0.9)])))
        #expect(try await risky.risk(of: archive, on: mailWindow) == Judgement(.delete, confidence: 0.51))
    }

    @Test func anUnknownTargetHasNoAnswer() async throws {
        let transport = StubTransport(Answers())
        let model = makeModel(transport)
        let unknown: [ScreenTarget] = [
            .element("gone"), .element("e5"), .element("e6"), .point(CGPoint(x: 900, y: 900)),
        ]
        for target in unknown {
            #expect(
                try await model.risk(of: .click(target, .single), on: mailWindow) == Judgement(nil, confidence: 0))
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func aPointIsJudgedByTheControlUnderIt() async throws {
        let transport = StubTransport(Answers())
        _ = try await makeModel(transport).risk(
            of: .click(.point(CGPoint(x: 210, y: 5)), .single), on: mailWindow)
        #expect(try body(of: transport.requests.first)["state"]?["step"] == .string("pressed button \"Delete\""))
    }

    @Test func aPointInsideALargerControlIsJudgedByWhatIsReallyThere() async throws {
        func hit(_ inner: ScreenElement) async throws -> (Judgement<Core.Confirmation.Kind?>, [URLRequest]) {
            let row = ScreenElement(
                id: "row", role: "AXRow", label: "Minutes", frame: CGRect(x: 0, y: 0, width: 500, height: 40))
            let transport = StubTransport(Answers())
            let judgement = try await makeModel(transport).risk(
                of: .click(.point(CGPoint(x: 5, y: 5)), .single), on: ScreenView(elements: [row, inner]))
            return (judgement, transport.requests)
        }
        for hidden in [
            element("i", ""), element("i", "Password", role: "AXTextField", isSecure: true),
            element("i", "Bin", role: "AXImage"),
        ] {
            let (judgement, requests) = try await hit(hidden)
            #expect(judgement == Judgement(nil, confidence: 0))
            #expect(requests.isEmpty)
        }
        let (_, requests) = try await hit(element("i", "Tuesday", role: "AXStaticText"))
        #expect(try body(of: requests.first)["state"]?["step"] == .string("pressed row \"Minutes\""))
    }

    @Test func actionsWithAnUnknownEffectHaveNoAnswer() async throws {
        let transport = StubTransport(Answers())
        let model = makeModel(transport)
        let addresses = [
            "file:///tmp/a", "shortcuts://run?name=x", "mailto:a@example.com", "https://me:pw@example.com",
        ]
        let calls =
            [ToolCall.type("words", into: nil)]
            + [
                "return", "Enter", "space", " ", "cmd+delete", "cmd+del", "for ward delete", "ctrl+m", "cmd + return",
                "shift+", "f5", "\r",
            ].map { .press($0) }
            + addresses.map { .openURL(URL(string: $0)!) }
        for call in calls {
            #expect(try await model.risk(of: call, on: mailWindow) == Judgement(nil, confidence: 0))
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func shortcutsAndHiddenPagesAreNamedForTheModel() async throws {
        let transport = StubTransport(Answers())
        let model = makeModel(transport)
        let steps: [(ToolCall, String)] = [
            (.press("Cmd+Shift+D"), "pressed the keys cmd+shift+d"),
            (.press("down"), "pressed the keys down"),
            (.openURL(URL(string: "https://example.com/")!), "opened the website https://example.com"),
            (
                .openURL(URL(string: "https://example.com/account/delete")!),
                "opened the website https://example.com, at a page that is not shown here"
            ),
        ]
        for (call, _) in steps { _ = try await model.risk(of: call, on: mailWindow) }
        for (request, (_, step)) in zip(transport.requests, steps) {
            #expect(try body(of: request)["state"]?["step"] == .string(step))
        }
        #expect(transport.requests.count == steps.count)
    }

    @Test func typedTextFieldContentAndAddressesStayOnTheMac() async throws {
        let field = element("f", "Notes: private draft", role: "AXTextArea")
        let screen = ScreenView(elements: [field, element("e2", "Archive", x: 100)])
        let transport = StubTransport(Answers())
        let model = makeModel(transport)
        _ = try await model.risk(of: .type("private words\n", into: .element("f")), on: screen)
        _ = try await model.risk(of: .openURL(URL(string: "https://example.com/private?a=1")!), on: screen)
        _ = try await model.decide(DecisionRequest("click archive", origin: .typed, screen: screen))
        _ = try await model.didWork(archive, for: "click archive", before: screen, after: screen)
        #expect(
            try body(of: transport.requests[0])["state"]?["step"]
                == .string("typed text into text area and pressed return"))
        #expect(
            try body(of: transport.requests[1])["state"]?["step"]
                == .string(
                    "opened the website https://example.com, at a page that is not shown here, with parameters that are not shown here"
                ))
        #expect(transport.requests.count == 4)
        for request in transport.requests {
            #expect(!String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("private"))
        }
    }

    @Test func lookingScrollingAndOpeningNeedNoModel() async throws {
        let model = makeModel(StubTransport { _ in (Data(), 503) })
        for call in [ToolCall.look, .scroll(.down, at: nil), .openApp("Mail"), .ask("Which one?")] {
            #expect(try await model.risk(of: call, on: mailWindow) == Judgement(nil, confidence: 1))
        }
    }
}

@Suite struct ResultTests {
    @Test func aClickIsConfirmedByTheModel() async throws {
        let transport = StubTransport(Answers().with(["worked": 0.7]))
        let worked = try await makeModel(transport).didWork(
            archive, for: "click archive", before: mailWindow, after: ScreenView())
        #expect(worked == Judgement(true, confidence: 0.7))
        let state = try #require(try body(of: transport.requests.first)["state"])
        #expect(state["request"] == .string("click archive"))
        #expect(state["before"]?["texts"] == .array([.string("Robin Example")]))

        let unsure = makeModel(StubTransport(Answers().with(["worked": 0.69])))
        #expect(try await unsure.didWork(archive, before: mailWindow, after: mailWindow).answer == false)
    }

    @Test func openingAndScrollingAreCheckedOnTheMac() async throws {
        let transport = StubTransport { _ in (Data(), 503) }
        let model = makeModel(transport)
        let safari = ScreenView(frontApp: "com.apple.Safari")
        for name in ["Safari", "com.apple.Safari"] {
            #expect(try await model.didWork(.openApp(name), before: mailWindow, after: safari).answer)
            #expect(try await !model.didWork(.openApp(name), before: mailWindow, after: mailWindow).answer)
        }
        let scrolled = ScreenView(elements: [element("e1", "Reply", x: 5)])
        let scroll = ToolCall.scroll(.down, at: nil)
        #expect(try await model.didWork(scroll, before: mailWindow, after: scrolled).answer)
        let field = ScreenView(
            elements: [ScreenElement(id: "e1", role: "AXTextField", label: "Search", frame: .zero)], cursor: "e1")
        #expect(try await model.didWork(.click(.element("e1"), .single), before: field, after: field).answer)
        #expect(try await !model.didWork(scroll, before: mailWindow, after: mailWindow).answer)
        #expect(try await !model.didWork(scroll, before: ScreenView(), after: ScreenView()).answer)
        #expect(transport.requests.isEmpty)
    }
}

@Suite struct SingleQuestionTests {
    @Test func aTargetComesFromTheListOrNotAtAll() async throws {
        let found = makeModel(StubTransport(.clicking("e2", 0.9)))
        #expect(
            try await found.locate("the archive button", on: mailWindow) == Judgement(.element("e2"), confidence: 0.9))
        let absent = makeModel(StubTransport(Answers.clicking("e2").with(["listed": 0.1])))
        #expect(try await absent.locate("the export button", on: mailWindow).answer == nil)
        #expect(try await absent.locate("anything", on: ScreenView()).answer == nil)
    }

    @Test func singleJudgementsFollowTheSameRules() async throws {
        let transport = StubTransport(Answers().with(["other_assistant": 0.9, "task": 0.2, "risky": 0.5]))
        let model = makeModel(transport)
        #expect(try await model.isAddressed("hey", context: []) == Judgement(false, confidence: 0.9))
        #expect(
            try await model.kind(of: "why", context: [Message(.assistant, "Done."), Message(.user, "why")])
                == Judgement(.chat, confidence: 0.8))
        #expect(try body(of: transport.requests.last)["state"]?["assistant_said_just_before"] == .string("Done."))
        #expect(try await model.directAction(for: "open Safari", on: mailWindow).answer == nil)
    }
}

@Suite struct PreparationTests {
    @Test func opensTheConnectionOnceWhileItLasts() async throws {
        let steps = Mutex<[StepTiming]>([])
        let transport = StubTransport(Answers())
        let model = makeModel(transport, report: { step in steps.withLock { $0.append(step) } })
        await model.prepare()
        await model.prepare()
        #expect(transport.requests.map { $0.url?.path() } == ["/api/v1/key"])
        _ = try await model.decide(DecisionRequest("open Safari", origin: .speech))
        #expect(steps.withLock { $0.map(\.step) } == [.connect, .build, .ask])
        #expect(steps.withLock { $0.allSatisfy { $0.duration > .zero && $0.outcome == .answered } })
    }

    @Test func findsTheAppsOfThisMac() {
        let apps = InstalledApp.all()
        #expect(apps.contains { $0.bundleIdentifier == "com.apple.Safari" })
        #expect(apps.first { $0.bundleIdentifier == "com.apple.iCal" }?.names.contains("Kalender") == true)
        #expect(Set(apps.map(\.bundleIdentifier)).count == apps.count)
        #expect(!apps.contains { $0.name.hasSuffix(".app") })
    }
}

/// What is kept from the model cannot be approved by it. None of these may even reach the network.
@Test func anOrderIsNeverToldFromHalfTheStep() async throws {
    let model = JevDecisionModel(key: { throw Problem.offline }, apps: { [] }, report: { _ in })
    let screen = ScreenView(elements: [
        ScreenElement(id: "f", role: "AXTextArea", label: "Message", frame: .zero),
        ScreenElement(
            id: "long", role: "AXButton", label: "Send " + String(repeating: "a", count: 500) + " and pay", frame: .zero
        ),
    ])
    for call: ToolCall in [
        .press("return"), .press("cmd+return"), .type("Hello\n", into: .element("f")),
        .type("a\tb", into: .element("f")), .type("a\u{3}", into: .element("f")), .click(.element("f"), .single),
        .click(.element("long"), .single),
        .openURL(URL(string: "https://example.com/pay?to=x")!), .click(.element("gone"), .single),
    ] {
        #expect(try await model.isOrdered(call, .send, by: "Send it", on: screen).answer == false)
    }
}
