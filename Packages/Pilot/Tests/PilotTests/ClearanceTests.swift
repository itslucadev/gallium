import Core
import Foundation
import Models
import Pilot
import Synchronization
import Testing

@testable import PilotLive

/// Says when the user has finished speaking.
private final class Sentence: Sendable {
    private let answers = AsyncStream<Bool>.makeStream()
    private let asked = Mutex<[Clearance.Need]>([])
    var needs: [Clearance.Need] { asked.withLock { $0 } }
    var clearance: Clearance {
        Clearance { need in
            self.asked.withLock { $0.append(need) }
            for await answer in self.answers.stream { return answer }
            return false
        }
    }
    func end(_ isMeant: Bool) {
        answers.continuation.yield(isMeant)
        answers.continuation.finish()
    }
}

/// While the user is still speaking everything is got ready, and nothing happens.
@Suite struct ClearanceTests {
    private func mac(_ label: String = "Archive") -> FakeMac {
        FakeMac().add("b", AXNode(role: "AXButton", title: label))
    }

    @Test(arguments: [true, false]) func aClickWaitsForTheEndOfTheSentence(isMeant: Bool) async throws {
        let (mac, sentence) = (mac(), Sentence())
        let tools = LiveTaskPilot(mac).tools(
            .standard, for: "Archive it", trust: .trusted, clearance: sentence.clearance)
        _ = await tools.run(.look)
        let click = Task { await tools.run(.click(.element("e1"), .single)) }
        while sentence.needs.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(mac[\.pressed].isEmpty)
        sentence.end(isMeant)
        let result = await click.value
        #expect(result.outcome == (isMeant ? .done : .failed))
        #expect(mac[\.pressed] == (isMeant ? ["b"] : []))
    }

    @Test func whatChangedMeanwhileIsNotClicked() async throws {
        let (mac, sentence) = (mac(), Sentence())
        let tools = LiveTaskPilot(mac).tools(
            .standard, for: "Archive it", trust: .trusted, clearance: sentence.clearance)
        _ = await tools.run(.look)
        let click = Task { await tools.run(.click(.element("e1"), .single)) }
        while sentence.needs.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        mac.update("b") { $0.title = "Delete" }
        sentence.end(true)
        #expect(await click.value.outcome != .done)
        #expect(mac[\.pressed].isEmpty)
    }

    @Test(arguments: [ConfirmationMode.ask, .full]) func nobodyIsAskedBeforeTheSentenceIsOver(
        _ mode: ConfirmationMode
    ) async throws {
        let (mac, sentence, user) = (mac("Send"), Sentence(), TestUser { _ in true })
        let tools = LiveTaskPilot(mac, user: user, mode: { mode }).tools(
            .standard, for: "Send it", trust: .trusted, clearance: sentence.clearance)
        _ = await tools.run(.look)
        let click = Task { await tools.run(.click(.element("e1"), .single)) }
        while sentence.needs.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(sentence.needs == [.consent])
        #expect(user.confirmations.isEmpty)
        sentence.end(false)
        #expect(await click.value.outcome == .failed)
        #expect(user.confirmations.isEmpty)
        #expect(mac[\.pressed].isEmpty)
    }

    @Test func harmlessStepsNeverLeadToAQuestion() async {
        let user = TestUser { _ in true }
        let mac = FakeMac()
        mac.change { $0.installed = [InstalledApp("Notes", "com.apple.Notes")] }
        let tools = LiveTaskPilot(mac, user: user).tools(
            .standard, for: "Open it", trust: .untrusted, clearance: .harmlessOnly)
        #expect(await tools.run(.openApp("Notes")).outcome == .done)
        let address = URL(string: "https://example.com/?name=Robin%20Miller&number=12345678")!
        #expect(await tools.run(.openURL(address)).outcome != .done)
        #expect(await tools.run(.ask("Which one?")).outcome != .done)
        #expect(user.confirmations.isEmpty && user.askedQuestions.isEmpty)
        #expect(mac[\.openedURLs].isEmpty)
    }

    @Test func aTaskThinksButDoesNotActUntilTheSentenceIsOver() async throws {
        let (mac, sentence) = (mac(), Sentence())
        let model = FakeModelAPI(replies: [
            [.toolRequest(ToolRequest(id: "1", name: "click", arguments: #"{"element":"e1"}"#))], [.text("Done.")],
        ])
        let turn = request("Archive it")
        let events = LiveTaskPilot(mac).run(
            turn, on: .api(model), caution: .standard, trust: .trusted, clearance: sentence.clearance
        ) { _ in }
        let task = Task { for try await _ in events {} }
        while sentence.needs.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.turns.count == 1 && mac[\.pressed].isEmpty)
        sentence.end(true)
        try await task.value
        #expect(mac[\.pressed] == ["b"])
    }
}

/// Reading a large window takes a second, so nothing is read twice without a reason.
@Suite struct ReadingTests {
    @Test func theJudgeAnswersWhileTheScreenIsRead() async {
        let views = Mutex<[ScreenView]>([])
        let mac = FakeMac().add("b", AXNode(role: "AXButton", title: "Archive"))
        let tools = LiveTaskPilot(
            mac,
            judge: { _, view in
                views.withLock { $0.append(view) }
                return nil
            }
        ).tools(.standard, trust: .trusted)
        _ = await tools.run(.look)
        #expect(await tools.run(.click(.element("e1"), .single)).outcome == .done)
        #expect(views.withLock { $0.count } == 1)
        #expect(mac[\.pressed] == ["b"])
    }

    @Test func aScreenThatChangedIsJudgedAgain() async {
        let labels = Mutex<[String]>([])
        let mac = FakeMac().add("b", AXNode(role: "AXButton", title: "Archive"))
            .add("t", AXNode(role: "AXStaticText", value: "One mail"))
        let tools = LiveTaskPilot(
            mac,
            judge: { _, view in
                labels.withLock { $0.append(view.elements.map(\.label).joined(separator: ", ")) }
                return view.elements.contains { $0.label == "All mails" } ? .delete : nil
            }
        ).tools(.standard, trust: .trusted)
        _ = await tools.run(.look)
        mac.update("t") { $0.value = "All mails" }
        // Nobody agrees, so it must not happen.
        #expect(await tools.run(.click(.element("e1"), .single)).outcome == .refused)
        #expect(labels.withLock { $0.last }?.contains("All mails") == true)
        #expect(mac[\.pressed].isEmpty)
    }

    @Test func openingAnAppReadsNothingBefore() async {
        let mac = FakeMac()
        for number in 0..<200 { mac.add(NodeRef(base: "t\(number)"), AXNode(role: "AXStaticText", value: "Text")) }
        mac.change { $0.installed = [InstalledApp("Notes", "com.apple.Notes")] }
        let atOpening = Mutex(0)
        mac.change { state in state.onOpen = { mac in atOpening.withLock { $0 = mac[\.reads] } } }
        _ = await LiveTaskPilot(mac).tools(.standard, trust: .trusted).run(.openApp("Notes"))
        #expect(atOpening.withLock { $0 } < 5)
    }

    /// The look from while the user spoke is good enough for a request, unless they clicked since.
    @Test(arguments: [false, true]) func aRequestBeginsWithTheLastLook(hasClicked: Bool) async throws {
        let mac = FakeMac().add("b", AXNode(role: "AXButton", title: "Archive"))
        let pilot = LiveTaskPilot(mac)
        // The app always listens for the emergency brake.
        let brakes = Task { for await _ in pilot.emergencyStops() {} }
        while mac[\.handler] == nil { await Task.yield() }
        _ = await pilot.tools(.standard, trust: .trusted).run(.look)
        #expect(mac[\.captures] == 1)
        if hasClicked { mac.input(.click, at: 1) }
        for try await _ in pilot.run(request("What is this?"), on: .api(FakeModelAPI(replies: [[.text("A mail.")]]))) {}
        #expect(mac[\.captures] == (hasClicked ? 2 : 1))
        brakes.cancel()
    }

    @Test func withoutWatchingAClickCannotBeRuledOut() async throws {
        let mac = FakeMac()
        let pilot = LiveTaskPilot(mac)
        _ = await pilot.tools(.standard, trust: .trusted).run(.look)
        for try await _ in pilot.run(request("What is this?"), on: .api(FakeModelAPI(replies: [[.text("A mail.")]]))) {}
        #expect(mac[\.captures] == 2)
    }
}

/// Gallium's pointer flies while the risk of a click is still being judged, and nothing else happens earlier.
@Suite struct EarlyPointerTests {
    private static let archive = CGPoint(x: 60, y: 75)
    private static let next = CGPoint(x: 60, y: 115)

    private func mac(flight: Duration = .milliseconds(20)) -> FakeMac {
        let mac = FakeMac().add("b", AXNode(role: "AXButton", title: "Archive"))
            .add("n", AXNode(role: "AXButton", title: "Next"))
        mac.change { $0.flight = flight }
        return mac
    }

    /// Clicks on Archive, then on Next.
    private func twoClicks(_ pilot: LiveTaskPilot) -> Task<Void, any Error> {
        let model = FakeModelAPI(replies: [
            [.toolRequest(ToolRequest(id: "1", name: "click", arguments: #"{"element":"e1"}"#))],
            [.toolRequest(ToolRequest(id: "2", name: "click", arguments: #"{"element":"e2"}"#))], [.text("Done.")],
        ])
        let events = pilot.run(request("Tidy up"), on: .api(model))
        return Task { for try await _ in events {} }
    }

    /// What can happen to the target meanwhile.
    @Test(arguments: 0..<3) func onlyThePointerDoesNotWaitForTheJudge(change: Int) async {
        let (mac, answer) = (mac(), Sentence())
        let tools = LiveTaskPilot(
            mac,
            judge: { _, _ in
                _ = await answer.clearance(.act)
                return nil
            }, judgement: .seconds(10)
        ).tools
        _ = await tools.run(.look)
        let click = Task { await tools.run(.click(.element("e1"), .single)) }
        #expect(await eventually { mac[\.pointerPath] == [Self.archive] })
        #expect(mac[\.pressed].isEmpty && mac[\.events].isEmpty)
        switch change {
        case 1: mac.update("b") { $0.title = "Delete" }
        case 2: mac.change { $0.nodes["b"] = nil }
        default: break
        }
        answer.end(true)
        #expect(await click.value.outcome == (change == 0 ? .done : .failed))
        #expect(mac[\.pressed] == (change == 0 ? ["b"] : []))
        #expect(mac[\.pointerPath] == [Self.archive, nil])
    }

    @Test func itRestsAtTheTargetDuringTheQuestionAndLeavesAfterANo() async throws {
        // The judge is faster than the pointer.
        let mac = mac(flight: .milliseconds(100))
        let user = TestUser { _ in
            #expect(mac[\.pointerPath] == [Self.archive])
            return false
        }
        let judge: RiskJudge = { call, _ in call == .click(.element("e1"), .single) ? .delete : nil }
        try await twoClicks(LiveTaskPilot(mac, user: user, judge: judge)).value
        #expect(user.confirmations.count == 1)
        #expect(mac[\.pointerPath] == [Self.archive, nil, Self.next, nil])
        #expect(mac[\.pressed] == ["n"])
    }

    /// The second time the stop arrives before the pointer can be seen.
    @Test(arguments: [false, true]) func aStopDuringTheFlightLeavesNoPointer(isBeforeItAppears: Bool) async throws {
        let mac = mac(flight: .seconds(20))
        if isBeforeItAppears {
            mac.change { state in
                state.onPointer = { mac in
                    mac.input(.escape(isRepeat: false), at: 1)
                    mac.input(.escape(isRepeat: false), at: 1.1)
                    usleep(100_000)
                }
            }
        }
        let judge: RiskJudge = { _, _ in
            try await Task.sleep(for: .seconds(20))
            return nil
        }
        let task = twoClicks(LiveTaskPilot(mac, judge: judge, judgement: .seconds(10)))
        #expect(await eventually { mac[\.pointerPath].contains(Self.archive) })
        mac.input(.escape(isRepeat: false), at: 2)
        mac.input(.escape(isRepeat: false), at: 2.1)
        _ = await task.result
        #expect(await eventually { mac[\.pointerPath].last == .some(nil) })
        try await Task.sleep(for: .milliseconds(50))
        #expect(mac[\.pointerPath].last == .some(nil))
        #expect(mac[\.pressed].isEmpty && mac[\.events].isEmpty)
    }
}
