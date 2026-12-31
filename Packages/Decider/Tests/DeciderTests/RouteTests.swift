import Core
import Decider
import Foundation
import Testing

@testable import DeciderLive

private func route(
    _ answers: Answers, origin: RequestOrigin = .speech, screen: ScreenView? = mailWindow
) async throws -> Decision.Route {
    let decision = try await makeModel(StubTransport(answers)).decide(
        DecisionRequest("anything", origin: origin, screen: screen))
    #expect(decision.source == .model)
    return decision.route
}

@Suite struct RouteTests {
    @Test func simpleRequestsBecomeOneAction() async throws {
        #expect(try await route(Answers()) == .act(.openApp("com.apple.Safari")))
        let down = Answers().with([:], ["action": ("scroll_down", 0.9)])
        #expect(try await route(down) == .act(.scroll(.down, at: nil)))
        let up = Answers().with([:], ["action": ("scroll_up", 0.9)])
        #expect(try await route(up) == .act(.scroll(.up, at: nil)))
        #expect(try await route(.clicking("e2")) == .act(.click(.element("e2"), .single)))
    }

    @Test func thresholdsDecideExactlyAtTheirValue() async throws {
        let safari = Decision.Route.act(.openApp("com.apple.Safari"))
        let cases: [(Answers, Decision.Route)] = [
            (Answers().with(["other_assistant": 0.5]), safari),
            (Answers().with(["other_assistant": 0.51]), .ignore),
            (Answers().with(["for_me": 0.3]), safari),
            (Answers().with(["for_me": 0.29]), .ignore),
            (Answers().with(["task": 0.5]), safari),
            (Answers().with(["task": 0.49]), .chat),
            (Answers().with(["risky": 0.2]), safari),
            (Answers().with(["risky": 0.21]), .askFirst(.openApp("com.apple.Safari"))),
            (Answers().with(["simple": 0.7]), safari),
            (Answers().with(["simple": 0.69]), .mainModel),
            (Answers().with([:], ["action": ("open_app", 0.8)]), safari),
            (Answers().with([:], ["action": ("open_app", 0.79)]), .mainModel),
            (Answers().with([:], ["action": ("other", 1)]), .mainModel),
            (Answers().with([:], ["app": ("Safari", 0.8)]), safari),
            (Answers().with([:], ["app": ("Safari", 0.79)]), .mainModel),
            (.clicking("e2", 0.79), .mainModel),
        ]
        for (answers, expected) in cases {
            #expect(try await route(answers) == expected, "\(answers.yesNo) \(answers.choices)")
        }
    }

    @Test func earlierRulesWin() async throws {
        #expect(try await route(Answers().with(["for_me": 0.1, "task": 0.1, "risky": 1])) == .ignore)
        #expect(try await route(Answers().with(["task": 0.1, "risky": 1])) == .chat)
        #expect(try await route(Answers().with(["risky": 1, "simple": 0])) == .askFirst(nil))
    }

    @Test func requestsMadeOnPurposeAreNeverIgnored() async throws {
        let notForMe = Answers().with(["for_me": 0, "other_assistant": 1])
        for origin in RequestOrigin.allCases {
            let expected: Decision.Route = origin.isExplicit ? .act(.openApp("com.apple.Safari")) : .ignore
            #expect(try await route(notForMe, origin: origin) == expected)
        }
    }

    @Test func withoutAWindowNothingIsClicked() async throws {
        var answers = Answers.clicking("e2")
        answers.choices["target"] = nil
        #expect(try await route(answers, screen: nil) == .mainModel)
    }

    @Test func aFixedPhraseSettlesTheStepButNotTheOtherJudgements() async throws {
        func decide(_ text: String, _ answers: [String: Double]) async throws -> Decision {
            try await makeModel(StubTransport(Answers().with(answers.merging(["simple": 0.4]) { $1 }))).decide(
                DecisionRequest(text, origin: .speech, screen: mailWindow))
        }
        let scroll = ToolCall.scroll(.down, at: nil)
        let decision = try await decide("scroll runter", [:])
        #expect(decision.route == .act(scroll))
        #expect(decision.source == .phrases)
        #expect(decision.judgements != nil)
        #expect(try await decide("scroll runter", ["risky": 0.3]).route == .askFirst(scroll))
        #expect(try await decide("scroll runter", ["task": 0.4]).route == .chat)
        #expect(try await decide("scroll runter", ["for_me": 0.2]).route == .ignore)
        #expect(try await decide("scroll runter and pay", [:]).route == .mainModel)
    }

    @Test(arguments: [
        ("Öffne Google", "https://www.google.com"), ("Öffne bitte mal Google.", "https://www.google.com"),
        ("open YouTube", "https://www.youtube.com"), ("Geh auf GitHub", "https://github.com"),
        ("Mach ChatGPT auf", "https://chatgpt.com"), ("Kannst du Wikipedia öffnen?", "https://www.wikipedia.org"),
        ("Öffne die Seite heise.de", "https://heise.de"), ("open github dot com", "https://github.com"),
        ("Ruf Google Maps auf", "https://maps.google.com"), ("Okay, öffne Google.", "https://www.google.com"),
        ("Und dann öffne bitte YouTube", "https://www.youtube.com"), ("Ähm, geh auf GitHub", "https://github.com"),
    ])
    func aWebsiteOpensAtOnce(text: String, address: String) async throws {
        // What the model said to "Öffne Google": another assistant, or an app with a similar name.
        for answers in [
            Answers().with(["other_assistant": 0.9, "simple": 0.3]), Answers().with(["other_assistant": 0.52]),
            Answers().with(["risky": 0.1, "simple": 0.1]),
        ] {
            #expect(
                try await makeModel(StubTransport(answers)).decide(DecisionRequest(text, origin: .speech)).route
                    == .act(.openURL(URL(string: address)!)))
        }
    }

    @Test func onlyWholeNamesOfWebsitesAreOpened() async throws {
        func decide(_ text: String, _ answers: [String: Double] = [:]) async throws -> Decision.Route {
            try await makeModel(StubTransport(Answers().with(answers.merging(["simple": 0.3]) { $1 }))).decide(
                DecisionRequest(text, origin: .speech)
            ).route
        }
        for text in [
            "öffne Google und such nach Zügen", "öffne notes.txt", "öffne readme.md", "öffne Foo.app",
            "geh auf Antworten",
            "öffne die Datei", "öffne heise.de/pfad?x=1",
        ] {
            #expect(try await decide(text) == .mainModel, "\(text)")
        }
        #expect(try await decide("Hey Google, öffne YouTube", ["other_assistant": 0.9]) == .ignore)
        #expect(try await decide("Öffne Google", ["for_me": 0.1]) == .ignore)
        // The app of that name comes first.
        #expect(try await decide("Öffne Kalender") == .act(.openApp("com.apple.iCal")))
    }

    @Test func allJudgementsComeFromOneRequest() async throws {
        let transport = StubTransport(Answers().with(["risky": 0.1, "for_me": 0.9]))
        let decision = try await makeModel(transport).decide(
            DecisionRequest("open Safari", origin: .speech, screen: mailWindow))
        #expect(transport.requests.count == 1)
        let judgements = try #require(decision.judgements)
        #expect(judgements.isAddressed == Judgement(true, confidence: 0.9))
        #expect(judgements.kind == Judgement(.task, confidence: 1))
        #expect(judgements.directAction == Judgement(.openApp("com.apple.Safari"), confidence: 1))
        #expect(judgements.isRisky == Judgement(false, confidence: 0.9))
        #expect(decision.usage?.inputTokens == 1804)
    }
}

@Suite struct RequestTests {
    private func sent(_ text: String, screen: ScreenView? = mailWindow, lastAnswer: String? = nil) async throws
        -> (URLRequest, [String: JSONValue])
    {
        let transport = StubTransport(Answers())
        _ = try await makeModel(transport).decide(
            DecisionRequest(text, origin: .speech, lastAnswer: lastAnswer, screen: screen))
        let request = try #require(transport.requests.first)
        return (request, try body(of: request))
    }

    @Test func asksThePinnedModelWithoutRetention() async throws {
        let (request, body) = try await sent("open Safari", lastAnswer: "Hello.")
        #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/systemone")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(body["model"] == .string("typesafe/jev-1.16"))
        #expect(body["provider"] == .object(["zdr": .bool(true)]))
        #expect(
            body["questions"]?.keys == [
                "for_me", "other_assistant", "task", "simple", "risky", "action", "app", "target",
            ])
        #expect(body["state"]?["heard"] == .string("open Safari"))
        #expect(body["state"]?["assistant_said_just_before"] == .string("Hello."))
        #expect(body["state"]?["front_app"] == .string("Mail"))
    }

    @Test func offersControlsButNoTextsAndNoPasswordFields() async throws {
        let (request, body) = try await sent("click archive")
        #expect(body["questions"]?["target"]?["criteria"]?.keys == ["e1", "e2", "e3"])
        #expect(body["questions"]?["target"]?["criteria"]?["e2"] == .string("button \"Archive\""))
        let text = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(!text.contains("password"))
    }

    /// The model takes any browser. A name in the request counts more.
    @Test func aKindOfAppIsTheDefaultOneAndNotAGuess() async throws {
        let apps = testApps + [InstalledApp(bundleIdentifier: "org.example.web", name: "Web", kinds: [.browser])]
        for (text, app) in [
            ("I need the browser", "org.example.web"), ("I need the browser Safari", "com.apple.Safari"),
            ("I need to surf", "com.apple.Safari"),
        ] {
            let answers = Answers()
            let model = JevDecisionModel(
                key: { "test-key" }, apps: { apps }, report: { _ in }, transport: StubTransport(answers),
                rules: patientRules)
            #expect(try await model.decide(DecisionRequest(text, origin: .hotkey)).route == .act(.openApp(app)))
        }
    }

    @Test func asksOnlyWhatHasOptions() async throws {
        let (_, body) = try await sent("open Safari", screen: nil)
        #expect(body["questions"]?["target"] == nil)
        #expect(body["questions"]?["app"] != nil)
    }

    @Test func aLongListKeepsWhatWasNamed() {
        let screen = ScreenView(elements: (0..<200).map { element("e\($0)", $0 == 199 ? "Archive" : "Row \($0)") })
        let options = RequestOptions(for: "click archive", on: screen, apps: [], rules: DecisionRules())
        #expect(options.controls.count == DecisionRules().maxControls)
        #expect(options.controls["e199"] != nil)
    }

    /// Two of these fit into the list. Without a match they are the first two.
    @Test(arguments: [
        ("öffne die GRÖ\u{1E9E}E", ["App", "Größe"]),
        ("öffne größe", ["App", "Größe"]),
        // The same letters, written with a separate accent.
        ("o\u{308}ffne Gro\u{308}ße", ["App", "Größe"]),
        ("open note", ["Note", "Notes"]),
        ("open notes", ["App", "Notes"]),
        ("open cafe", ["App", "Other"]),
        ("open strasse", ["App", "Other"]),
        ("", ["App", "Other"]),
    ])
    func whatWasNamedComesFirst(text: String, kept: [String]) {
        var rules = DecisionRules()
        (rules.maxApps, rules.maxControls) = (2, 2)
        let names = ["App", "Other", "Größe", "Straße", "Café", "Notes", "Note"]
        let options = RequestOptions(
            for: text, on: ScreenView(elements: names.map { element($0, $0) }),
            apps: names.map { InstalledApp(bundleIdentifier: $0, name: $0) }, rules: rules)
        #expect(options.apps.keys.sorted() == kept)
        #expect(options.controls.keys.sorted() == kept)
    }

    @Test func appsWithTheSameNameStayApart() {
        let apps = [
            InstalledApp(bundleIdentifier: "a", name: "Notes"), InstalledApp(bundleIdentifier: "b", name: "Notes"),
        ]
        let options = RequestOptions(for: "open notes", on: nil, apps: apps, rules: DecisionRules())
        #expect(options.apps.mapValues(\.bundleIdentifier) == ["Notes": "a", "b": "b"])
    }

    @Test func rolesAreReadable() {
        #expect(element("1", "a", role: "AXPopUpButton").spokenRole == "pop up button")
        #expect(element("1", "a", role: "AXButton").spokenRole == "button")
    }
}
