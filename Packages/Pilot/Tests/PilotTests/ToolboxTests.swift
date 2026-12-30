import Core
import CoreGraphics
import Decider
import Foundation
import Models
import Pilot
import Testing

@testable import PilotLive

private func button(_ title: String) -> AXNode { AXNode(role: "AXButton", title: title) }
private func field(_ title: String, secret: Bool = false) -> AXNode {
    AXNode(role: "AXTextField", subrole: secret ? "AXSecureTextField" : "", title: title)
}

@Suite struct ActingTests {
    @Test func clicksAndReturnsTheNewScreen() async {
        let mac = FakeMac().add("next", button("Next"))
        mac.change { $0.onPress = { mac, _ in mac.update("next") { $0.title = "Second page" } } }
        let result = await LiveTaskPilot(mac).tools.click("Next")
        #expect(result.outcome == .done)
        #expect(mac[\.pressed] == ["next"])
        #expect(result.screen?.elements.map(\.label) == ["Second page"])
        #expect(result.screen?.image != nil)
        #expect(mac[\.events].isEmpty, "the user's pointer stays where it is")
    }

    @Test func quitsWithoutAQuestionAlsoInARiskyRequest() async {
        let mac = FakeMac()
        mac.change {
            $0.installed = [
                InstalledApp("Notes", "com.apple.Notes"), InstalledApp("Draft", "com.example.draft"),
                InstalledApp("Terminal", "com.apple.Terminal"),
            ]
            $0.running = ["com.apple.Notes", "com.example.draft", "com.apple.Terminal"]
            $0.stubborn = ["com.example.draft"]
        }
        let user = TestUser()
        let tools = LiveTaskPilot(mac, user: user).tools(.mustConfirm(.other))
        #expect(await tools.run(.quitApp("Notes")).outcome == .done)
        #expect(!mac[\.running].contains("com.apple.Notes"))
        // It is not open any more.
        #expect(await tools.run(.quitApp("Notes")).outcome == .failed)
        // It asks about unsaved changes.
        let waiting = await tools.run(.quitApp("Draft"))
        #expect(waiting.outcome == .failed && waiting.text.contains("still open"))
        #expect(user.confirmations.isEmpty)
        // Something may still run in there.
        #expect(await tools.run(.quitApp("Terminal")).outcome == .refused)
        #expect(user.confirmations.map(\.kind) == [.close])
    }

    @Test func clicksWithThePointerWhereAccessibilityCannot() async {
        let mac = FakeMac().add("next", button("Next"))
        mac.change { $0.pressResult = .unsupported }
        _ = await LiveTaskPilot(mac).tools.click("Next")
        #expect(mac[\.events] == [.click(.left, CGPoint(x: 60, y: 75), count: 1), .movePointer(CGPoint(x: 5, y: 5))])
    }

    @Test func anUnclearPressIsNotRepeated() async {
        let mac = FakeMac().add("next", button("Next"))
        mac.change { $0.pressResult = .uncertain }
        _ = await LiveTaskPilot(mac).tools.click("Next")
        #expect(mac[\.pressed] == ["next"])
        #expect(mac[\.events].isEmpty)
    }

    @Test func pointsAreJudgedByWhatIsReallyThere() async {
        let mac = FakeMac().add("next", button("Next"))
        let user = TestUser()
        let tools = LiveTaskPilot(mac, user: user).tools
        // The screenshot has half the size of the display.
        let harmless = await tools.act { _ in .click(.point(CGPoint(x: 30, y: 37)), .single) }
        #expect(harmless.outcome == .done)
        mac.add(
            "send",
            {
                var node = button("Send")
                node.frame = CGRect(x: 300, y: 300, width: 80, height: 40)
                return node
            }())
        mac.add("text", AXNode(role: "AXStaticText", frame: CGRect(x: 310, y: 310, width: 20, height: 20)), to: "send")
        let risky = await tools.act { _ in .click(.point(CGPoint(x: 157, y: 157)), .single) }
        #expect(risky.outcome == .refused)
        #expect(user.confirmations.map(\.kind) == [.send])
        #expect(await tools.act { _ in .click(.point(CGPoint(x: 9999, y: 1)), .single) }.outcome == .failed)
    }

    @Test func thePointerThinksBetweenActionsAndRestsWhileTheUserDecides() async {
        let mac = FakeMac().add("next", button("Next")).add("send", button("Send"))
        let user = TestUser { _ in
            #expect(mac[\.thoughts].last == false)
            return true
        }
        let tools = LiveTaskPilot(mac, user: user).tools
        #expect(await tools.click("Next").outcome == .done)
        #expect(mac[\.thoughts] == [false, true])
        #expect(await tools.click("Send").outcome == .done)
        #expect(mac[\.thoughts] == [false, true, false, true, false, true])
    }

    @Test func pressesNoKeyWhileTheUserTypesToGallium() async {
        let mac = FakeMac().add("a", field("Title"))
        mac.setFocus("a")
        mac.change { $0.hasOwnKeyboard = true }
        let typed = await LiveTaskPilot(mac).tools.act { .type("hello", into: .element($0.id("Title"))) }
        let pressed = await LiveTaskPilot(mac).tools.act { _ in .press("tab") }
        #expect(typed.outcome == .failed && pressed.outcome == .failed)
        #expect(mac[\.events].isEmpty)
    }

    @Test func looksAgainAfterTheUserHasTypedToGallium() async {
        let mac = FakeMac().add("a", field("Title"))
        mac.setFocus("a")
        // The user clicks the orb in the middle of the text and is soon done.
        mac.change {
            $0.onEvent = { mac, event in
                guard case .text = event, mac[\.events].count == 1 else { return }
                mac.change { $0.hasOwnKeyboard = true }
                Task {
                    try? await Task.sleep(for: .milliseconds(15))
                    mac.change { $0.hasOwnKeyboard = false }
                }
            }
        }
        let tools = LiveTaskPilot(mac).tools
        let text = "a text that needs more than one piece"
        // What was agreed to before the wait does not count after it.
        #expect(await tools.act { .type(text, into: .element($0.id("Title"))) }.outcome != .done)
        #expect(mac[\.events].count == 1)
        #expect(await tools.act { .type("more", into: .element($0.id("Title"))) }.outcome == .done)
    }

    @Test func typesIntoTheChosenField() async {
        let mac = FakeMac().add("a", field("Title")).add("b", field("Text"))
        mac.setFocus("a")
        let text = "Grüße 👋🏽 an alle, die das hier lesen"
        let result = await LiveTaskPilot(mac).tools.act { .type(text, into: .element($0.id("Text"))) }
        #expect(result.outcome == .done)
        #expect(mac.typedText == text)
        #expect(await mac.frontmost()?.process == 1)
        #expect(mac.node(FakeMac.root(1))?.focusedElement == "b")
    }

    @Test func stopsTypingWhenTheCursorMovesToAPasswordField() async {
        let mac = FakeMac().add("name", field("Name")).add("secret", field("Secret", secret: true))
        mac.setFocus("name")
        mac.change { $0.onEvent = { mac, _ in mac.setFocus("secret") } }
        let result = await LiveTaskPilot(mac).tools.act { _ in .type("a text longer than one piece", into: nil) }
        #expect(result.outcome == .failed)
        #expect(mac[\.events].count == 1)
    }

    @Test func piecesKeepCharactersWhole() {
        let family = "👨‍👩‍👧‍👦"
        let pieces = LiveActionExecutor.pieces(of: String(repeating: family, count: 5) + "\r\nx\ty")
        #expect(pieces.contains { $0.content == .key(.return) } && pieces.contains { $0.content == .key(.tab) })
        for case .text(let text) in pieces.map(\.content) where text.contains("👨") {
            #expect(text.replacing(family, with: "").isEmpty)
        }
    }

    @Test func opensAppsByExactNameOnly() async {
        let mac = FakeMac()
        mac.change {
            $0.installed = [
                InstalledApp("Notes", "com.apple.Notes"), InstalledApp("Mail", "com.apple.mail"),
                InstalledApp("Preview", "com.apple.Preview"), InstalledApp("Preview Pro", "com.other.preview"),
                InstalledApp("Terminal", "com.apple.Terminal"),
                InstalledApp("Prompt", "org.prompt", runsCommands: true),
            ]
        }
        let tools = LiveTaskPilot(mac).tools
        #expect(await tools.run(.openApp("notes")).outcome == .done)
        #expect(await mac.frontmost()?.bundleIdentifier == "com.apple.Notes")
        #expect(await tools.run(.openApp("Prev")).outcome == .failed)
        #expect(await tools.run(.openApp("/tmp/Notes.app")).outcome == .failed)
        for name in ["Terminal", "term", "com.apple.terminal", "Prompt", "Prom"] {
            #expect(await tools.run(.openApp(name)).outcome == .refused, "\(name)")
        }
        #expect(await mac.frontmost()?.bundleIdentifier == "com.apple.Notes")
        mac.change { $0.installed.append(InstalledApp("Passwords", "com.apple.Passwords")) }
        let user = TestUser()
        #expect(await LiveTaskPilot(mac, user: user).tools.run(.openApp("Passwords")).outcome == .refused)
        #expect(user.askedQuestions.isEmpty)
    }

    @Test func theBrowserIsTheOneChosenInMacOS() async {
        let mac = FakeMac()
        mac.change {
            $0.installed = [
                InstalledApp("BrowserStack", "com.other.stack"), InstalledApp("Search", "com.example.search"),
                InstalledApp("Mail", "com.apple.mail"), InstalledApp("Prompt", "org.prompt", runsCommands: true),
            ]
            $0.defaults = [.browser: "com.example.search", .mail: "com.example.gone", .textEditor: "org.prompt"]
        }
        let tools = LiveTaskPilot(mac).tools
        #expect(await tools.run(.openApp("Browser")).outcome == .done)
        #expect(await mac.frontmost()?.bundleIdentifier == "com.example.search")
        // An app that is really called that comes first.
        #expect(await tools.run(.openApp("mail")).outcome == .done)
        #expect(await mac.frontmost()?.bundleIdentifier == "com.apple.mail")
        // The gate judges the app and not what it is called.
        #expect(await tools.run(.openApp("text editor")).outcome == .refused)
        #expect(await tools.run(.quitApp("music player")).outcome == .failed)
    }

    @Test func theModelKnowsTheDefaultApps() {
        let text = PilotPrompt.instructions("General", defaults: [.mail: "b.mail", .browser: "a.web"])
        #expect(text.hasSuffix("The user's default apps are browser: a.web, mail: b.mail."))
        #expect(PilotPrompt.instructions("General", defaults: [:]).hasSuffix(PilotPrompt.rules))
    }

    @Test func scrollsDownInTheWindow() async {
        let mac = FakeMac()
        #expect(await LiveTaskPilot(mac).tools.act { _ in .scroll(.down, at: nil) }.outcome == .done)
        let amounts = mac[\.events].map { if case .scroll(0, let y, _) = $0 { y } else { 0 } }
        #expect(amounts.count == 6 && amounts.allSatisfy { $0 < 0 })
    }

    @Test func aWebsiteOpensInTheBrowserInFront() async {
        let site = ToolCall.openURL(URL(string: "https://example.com")!)
        let other = RunningApp(process: 9, bundleIdentifier: "com.google.Chrome", name: "Chrome")
        for (front, browser) in [("com.apple.Safari", "Example"), ("com.apple.Notes", "Chrome")] {
            let mac = FakeMac(app: front)
            mac.change { $0.defaultBrowser = other }
            #expect(await LiveTaskPilot(mac).tools.run(site).outcome == .done)
            #expect(mac[\.browsers] == [browser], "\(front)")
        }
    }

    /// Otherwise it looks as if nothing had happened, and the page in front would be replaced.
    @Test func aBrowserThatStaysBehindIsBroughtToTheFront() async {
        let mac = FakeMac(app: "com.apple.Notes")
        mac.change {
            $0.defaultBrowser = RunningApp(process: 9, bundleIdentifier: "com.google.Chrome", name: "Chrome")
            $0.staysBehind = true
        }
        let result = await LiveTaskPilot(mac).tools.run(.openURL(URL(string: "https://example.com")!))
        #expect(result.outcome == .done && mac[\.front] == 9)
        #expect(mac[\.openedURLs].count == 1)
    }

    /// Called a failure, it would be opened again.
    @Test func whatIsDoneCountsWithoutAPictureToo() async {
        let mac = FakeMac()
        mac.change { $0.mayCapture = false }
        let result = await LiveTaskPilot(mac).tools.run(.openURL(URL(string: "https://a.com")!))
        #expect(result.outcome == .done && result.screen != nil && result.screen?.image == nil)
        #expect(mac[\.openedURLs].count == 1)
    }

    @Test func missingPermissionsAreNamed() async throws {
        let mac = FakeMac()
        mac.change { $0.canWatch = false }
        #expect(await LiveTaskPilot(mac).tools.run(.openURL(URL(string: "https://a.com")!)).outcome == .failed)
        #expect(mac[\.openedURLs].isEmpty, "without the emergency brake nothing runs")

        for (path, permission) in [
            (\FakeMac.State.isTrusted, Permission.accessibility), (\.mayCapture, .screenRecording),
        ] {
            let mac = FakeMac()
            mac.state.withLock { $0[keyPath: path] = false }
            let look = ModelEvent.toolRequest(ToolRequest(id: "1", name: "look", arguments: "{}"))
            await #expect(throws: Problem.permissionMissing(permission)) {
                for try await _ in LiveTaskPilot(mac).run(request("Hi"), on: .api(FakeModelAPI(replies: [[look]]))) {}
            }
            // A question does not need them.
            let answer = FakeModelAPI(replies: [[.text("Paris")]])
            for try await event in LiveTaskPilot(mac).run(request("Capital of France?"), on: .api(answer)) {
                #expect(event == .text("Paris"))
            }
        }
    }
}

@Suite struct ConsentTests {
    private static func mac() -> FakeMac { FakeMac().add("send", button("Send")).add("next", button("Next")) }

    @Test func runsAfterAYesAndAsksOnce() async {
        let mac = Self.mac()
        let user = TestUser { _ in true }
        #expect(await LiveTaskPilot(mac, user: user, judge: { _, _ in .send }).tools.click("Send").outcome == .done)
        #expect(mac[\.pressed] == ["send"])
        #expect(user.confirmations.map(\.target) == ["Send"])
    }

    @Test func aNoIsANo() async {
        let mac = Self.mac()
        #expect(await LiveTaskPilot(mac).tools.click("Send").outcome == .refused)
        #expect(mac[\.pressed].isEmpty)
    }

    @Test func noAnswerIsANo() async {
        let mac = Self.mac()
        // Ignores being cancelled and says yes far too late.
        let user = TestUser { _ in
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { continuation.resume(returning: true) }
            }
        }
        let pilot = LiveTaskPilot(mac, user: user, confirmation: .milliseconds(30))
        #expect(await pilot.tools.click("Send").outcome == .refused)
        try? await Task.sleep(for: .milliseconds(250))
        #expect(mac[\.pressed].isEmpty)
    }

    /// Everything that can change while the user reads the question.
    @Test(arguments: 0..<6) func aChangedScreenDoesNotGetTheClick(change: Int) async {
        let mac = Self.mac()
        let user = TestUser { _ in
            switch change {
            case 0: mac.update("send") { $0.title = "Pay" }
            case 1: mac.update("send") { $0.help = "Deletes everything" }
            case 2: mac.change { $0.nodes["send"] = nil }
            case 3:
                mac.change { state in
                    state.apps.append(RunningApp(process: 2, bundleIdentifier: "com.other", name: "Other"))
                    state.front = 2
                }
            case 4: mac.update("send") { $0.isEnabled = false }
            default: mac.update("send") { $0.role = "AXLink" }
            }
            return true
        }
        #expect(await LiveTaskPilot(mac, user: user).tools.click("Send").outcome == .failed)
        #expect(mac[\.pressed].isEmpty && mac[\.events].isEmpty)
    }

    @Test func aMenuMayCloseWhileTheUserAgrees() async {
        for changes in [false, true] {
            let mac = FakeMac()
            mac.change { state in
                state.nodes["menu"] = AXNode(role: "AXMenu", frame: CGRect(x: 0, y: 0, width: 200, height: 200))
                state.nodes[FakeMac.root(1)]?.children = ["menu"]
            }
            mac.add("item", AXNode(role: "AXMenuItem", title: "Delete Note"), to: "menu")
            let user = TestUser { _ in
                mac.change { $0.nodes[FakeMac.root(1)]?.children = [] }
                if changes { mac.update("item") { $0.title = "Delete All Notes" } }
                return true
            }
            #expect(
                await LiveTaskPilot(mac, user: user).tools.click("Delete Note").outcome == (changes ? .failed : .done))
            #expect(mac[\.pressed] == (changes ? [] : ["item"]))
        }
    }

    @Test func aWindowInFrontDoesNotGetThePointerClick() async {
        let mac = Self.mac()
        mac.change { $0.pressResult = .unsupported }
        let user = TestUser { _ in
            mac.add(
                "overlay", AXNode(role: "AXButton", title: "Pay", frame: CGRect(x: 0, y: 0, width: 900, height: 700)))
            return true
        }
        #expect(await LiveTaskPilot(mac, user: user).tools.click("Send").outcome == .failed)
        #expect(mac[\.events].isEmpty)
    }

    @Test func aChangeSinceTheLastLookIsNoticedToo() async {
        let mac = Self.mac()
        let tools = LiveTaskPilot(mac).tools
        guard let screen = await tools.run(.look).screen else { return }
        mac.update("next") { $0.title = "Archive all" }
        #expect(await tools.run(.click(.element(screen.id("Next")), .single)).outcome == .failed)
        // An old id never means a new element.
        mac.change { $0.nodes["window"]?.children = [] }
        mac.add("new", button("Next"))
        #expect(await tools.run(.click(.element(screen.id("Next")), .single)).outcome == .failed)
        #expect(mac[\.pressed].isEmpty)
    }

    /// Some browsers never say where the cursor is.
    @Test func typingInAnAppThatHidesItsCursorAsksNothing() async {
        let mac = FakeMac(app: "com.officecommun.search")
            .add("address", AXNode(role: "AXTextField", title: "Search or enter address"))
        mac.change { $0.onEvent = { mac, _ in mac.setFocus(nil) } }
        let user = TestUser()
        let tools = LiveTaskPilot(mac, user: user, judge: { _, _ in .other }).tools(.standard, trust: .untrusted)
        _ = await tools.run(.look)
        #expect(await tools.run(.type("cute piglets", into: nil)).outcome == .done)
        // Also a second time, although nothing changes on the screen.
        for _ in 0..<2 {
            let result = await tools.run(.click(.element("e1"), .single))
            #expect(result.outcome == .done && result.text.contains("The screen changed"))
            #expect(result.screen?.cursor == "e1")
        }
        #expect(await tools.run(.type("cute piglets\n", into: nil)).outcome == .done)
        #expect(user.confirmations.isEmpty)
        #expect(mac.typedText.hasSuffix("cute piglets⏎"))
    }

    /// In a mail app "#" deletes the mail that is open.
    @Test func lettersAreNotTypedAsShortcuts() async {
        let mac = FakeMac(app: "com.apple.mail").add("note", AXNode(role: "AXTextArea", title: "Note"))
        let user = TestUser()
        let tools = LiveTaskPilot(mac, user: user).tools
        _ = await tools.run(.look)
        #expect(await tools.run(.type("#", into: nil)).outcome == .failed)
        #expect(await tools.run(.press("e")).outcome == .failed)
        #expect(mac[\.events].isEmpty && user.confirmations.isEmpty)
        mac.setFocus("note")
        _ = await tools.run(.look)
        #expect(await tools.run(.type("#", into: nil)).outcome == .done)
    }

    @Test func aHintCanOnlyMakeItStricter() async {
        let mac = Self.mac()
        let no = TestUser()
        #expect(await LiveTaskPilot(mac, user: no).tools(.mustConfirm(.send)).click("Next").outcome == .refused)
        #expect(no.confirmations.map(\.kind) == [.send])
        #expect(await LiveTaskPilot(Self.mac(), user: no).tools(.mustConfirm(.other)).click("Next").outcome == .done)
        let yes = TestUser { _ in true }
        #expect(await LiveTaskPilot(mac, user: yes).tools(.mustConfirm(.buy)).click("Next").outcome == .done)
        #expect(yes.confirmations.count == 1)
        mac.add("secret", field("Password", secret: true))
        let result = await LiveTaskPilot(mac, user: yes).tools(.mustConfirm(.other)).act {
            .type("a", into: .element($0.id("Password")))
        }
        #expect(result.outcome == .refused && mac.typedText.isEmpty)
    }

    @Test func aJudgeCanOnlyMakeItStricter() async {
        struct Broken: Error {}
        func outcome(_ label: String, trust: Trust = .trusted, _ judge: @escaping RiskJudge) async -> (
            ToolResult.Outcome, [Core.Confirmation.Kind]
        ) {
            let user = TestUser()
            let result = await LiveTaskPilot(Self.mac(), user: user, judge: judge).tools(.standard, trust: trust)
                .click(label)
            return (result.outcome, user.confirmations.map(\.kind))
        }
        #expect(await outcome("Next") { _, _ in .pay } == (.refused, [.pay]))
        #expect(await outcome("Next") { _, _ in nil } == (.done, []))
        #expect(await outcome("Send") { _, _ in nil } == (.refused, [.send]))
        // What nobody knows, and closing, are no reason to ask.
        #expect(await outcome("Next") { _, _ in .other } == (.done, []))
        // Failing or slow: the rules decide alone.
        #expect(await outcome("Next") { _, _ in throw Broken() } == (.done, []))
        #expect(await outcome("Next", trust: .untrusted) { _, _ in throw Broken() } == (.done, []))
        #expect(await outcome("Send") { _, _ in throw Broken() } == (.refused, [.send]))
        #expect(
            await outcome("Next") { _, _ in
                try await Task.sleep(for: .seconds(9))
                return .pay
            } == (.done, []))
    }

    @Test func onlyAMissingKeyLeavesTheRulesAlone() async throws {
        var model = FakeDecisionModel()
        model.problem = .notSignedIn(service: "x")
        #expect(try await LiveTaskPilot.judge(model)(.press("a"), ScreenView()) == nil)
        for problem in [Problem.offline, .invalidKey(service: "x"), .unavailable(service: "x")] {
            model.problem = problem
            let judge = LiveTaskPilot.judge(model)
            await #expect(throws: problem) { try await judge(.press("a"), ScreenView()) }
        }
    }

    @Test func galliumNeverPressesItsOwnButtons() async {
        let mac = Self.mac()
        mac.change { state in
            state.apps.append(RunningApp(process: 9, bundleIdentifier: FakeMac.ownApp, name: "Gallium"))
            state.owners["yes"] = 9
        }
        mac.add(
            "yes", AXNode(role: "AXButton", title: "Go ahead", frame: CGRect(x: 600, y: 600, width: 100, height: 40)))
        mac.update("window") { $0.children.removeAll { $0 == "yes" } }
        let user = TestUser { _ in true }
        let tools = LiveTaskPilot(mac, user: user).tools
        #expect(await tools.act { _ in .click(.point(CGPoint(x: 325, y: 310)), .single) }.outcome == .failed)
        mac.change { $0.front = 9 }
        #expect(await tools.act { _ in .press("return") }.outcome == .failed)
        // Reading its own windows would touch AppKit away from the main thread, and the user means what is behind them.
        let own = await tools.run(.look).screen
        #expect(own?.elements.isEmpty == true && own?.frontApp == nil && own?.image != nil)
        #expect(mac[\.pressed].isEmpty && mac[\.events].isEmpty && user.confirmations.isEmpty)
    }

    @Test func commandsInPiecesAreStopped() async {
        let mac = FakeMac().add("note", AXNode(role: "AXTextArea", title: "Note"))
        mac.setFocus("note")
        let tools = LiveTaskPilot(mac).tools
        #expect(await tools.act { _ in .type("rm", into: nil) }.outcome == .done)
        #expect(await tools.act { _ in .press("space") }.outcome == .done)
        #expect(await tools.act { _ in .type("-rf ~", into: nil) }.outcome == .refused)
        #expect(!mac.typedText.contains("~"))
    }
}

@Suite struct LoginTests {
    private static func mac() -> FakeMac {
        FakeMac().add("name", field("Email")).add("secret", field("Password", secret: true))
    }

    @Test func handsOverAndContinuesOnceTheUserIsSignedIn() async {
        let mac = Self.mac()
        // Signs in without ever answering the question.
        let user = TestUser(answer: { _ in
            mac.change { state in
                state.nodes["window"]?.children = []
                state.nodes["secret"] = nil
            }
            mac.add("inbox", button("Inbox"))
            // Not even when it is cancelled.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) { continuation.resume() }
            }
            return nil
        })
        let result = await LiveTaskPilot(mac, user: user).tools.act {
            .type("hunter2", into: .element($0.id("Password")))
        }
        #expect(result.outcome == .done)
        #expect(result.screen?.elements.map(\.label) == ["Inbox"])
        #expect(user.askedQuestions.count == 1)
        #expect(mac.typedText.isEmpty)
    }

    @Test func staysOutWithoutAnAnswer() async {
        let mac = Self.mac()
        let result = await LiveTaskPilot(mac).tools.act { .type("hunter2", into: .element($0.id("Password"))) }
        #expect(result.outcome == .refused)
        #expect(mac.typedText.isEmpty)
    }

    @Test func secretsAreNotRead() async {
        let mac = Self.mac()
        mac.update("secret") { $0.value = "hunter2" }
        mac.add(
            "shown",
            {
                var node = field("Password again")
                node.value = "hunter3"
                return node
            }())
        let view = await LiveTaskPilot(mac).tools.run(.look).screen
        #expect(view?.elements.filter(\.isSecure).count == 2)
        #expect(view?.elements.contains { $0.label.contains("hunter") } == false)
        #expect(mac[\.hidden].contains("com.1password.1password"))
        mac.change { $0.apps[0].bundleIdentifier = "com.1password.1password" }
        #expect(await LiveTaskPilot(mac).tools.run(.look).screen?.elements.isEmpty == true)
    }
}

func request(_ text: String, conversation: UUID = UUID()) -> Turn {
    Turn(conversation: conversation, instructions: "Test", messages: [Message(.user, text)])
}
