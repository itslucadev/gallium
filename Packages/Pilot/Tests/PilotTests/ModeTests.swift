import Core
import Foundation
import Models
import Pilot
import Synchronization
import Testing

@testable import PilotLive

private func button(_ title: String) -> AXNode { AXNode(role: "AXButton", title: title) }

private struct Clicked {
    let asked: Int
    let pressed: [NodeRef]
}

@Suite struct ModeTests {
    /// Clicks the button in this mode and returns what the user was asked and what was pressed.
    private func click(
        _ label: String, _ mode: ConfirmationMode, orderJudge: OrderJudge? = nil,
        judge: RiskJudge? = { _, _ in nil }, order: String = "Do it", around: String = "",
        caution: Caution = .standard
    ) async -> Clicked {
        var mac = FakeMac().add("b", button(label))
        if !around.isEmpty { mac = mac.add("t", AXNode(role: "AXStaticText", title: around)) }
        let user = TestUser { _ in false }
        let pilot = LiveTaskPilot(mac, user: user, judge: judge, orderJudge: orderJudge, mode: { mode })
        let tools = pilot.tools(caution, for: order)
        _ = await tools.run(.look)
        _ = await tools.run(.click(.element("e1"), .single))
        return Clicked(asked: user.confirmations.count, pressed: mac[\.pressed])
    }

    @Test func fullAccessNeverAsks() async {
        for label in ["Send", "Delete", "Buy now", "Pay"] {
            let result = await click(label, .full, caution: .mustConfirm(.other))
            #expect(result.asked == 0, "\(label)")
            #expect(result.pressed == ["b"], "\(label)")
        }
        #expect(await click("Send", .ask, orderJudge: { _, _, _, _ in true }).asked == 1)
    }

    @Test func autoAsksUnlessTheUserOrderedIt() async {
        let orders = Mutex<[String]>([])
        let yes: OrderJudge = { _, _, _, order in
            orders.withLock { $0.append(order) }
            return true
        }
        let ordered = await click("Send", .auto, orderJudge: yes, order: "Press send")
        #expect(ordered.asked == 0)
        #expect(ordered.pressed == ["b"])
        #expect(orders.withLock { $0 } == ["Press send"])
        let no: OrderJudge = { _, _, _, _ in false }
        let broken: OrderJudge = { _, _, _, _ in throw Problem.offline }
        for judge in [nil, no, broken] {
            let result = await click("Send", .auto, orderJudge: judge)
            #expect(result.asked == 1)
            #expect(result.pressed.isEmpty)
        }
        #expect(await click("Send", .auto, orderJudge: yes, order: "").asked == 1, "nobody said anything")
        #expect(await click("Pay", .auto, orderJudge: yes).asked == 1, "money always needs a yes")
        #expect(await click("Buy now", .auto, orderJudge: yes).asked == 1)
    }

    /// Neither button says that it costs money.
    @Test func hiddenPurchasesAskInAutoToo() async {
        let yes: OrderJudge = { _, _, _, _ in true }
        #expect(await click("Confirm", .auto, orderJudge: yes).asked == 0)
        #expect(await click("Confirm", .auto, orderJudge: yes, around: "Order total 89 EUR, pay by card").asked == 1)
        for label in ["Submit", "Send"] {
            let result = await click(label, .auto, orderJudge: yes, around: "Order total 89 EUR, pay by card")
            #expect(result.asked == 1, "\(label)")
        }
        for judge: RiskJudge? in [nil, { @Sendable _, _ in .buy }, { @Sendable _, _ in throw Problem.offline }] {
            #expect(await click("Send", .auto, orderJudge: yes, judge: judge).asked == 1)
        }
    }

    @Test func aWindowThatWasNotReadCompletelyMayCostMoney() {
        var screen = ScreenState(view: ScreenView())
        let press = Action(.press("cmd+return"))
        #expect(!RuleGate().mayCostMoney(press, .send, in: screen))
        screen.hasMoreElements = true
        #expect(RuleGate().mayCostMoney(press, .send, in: screen))
    }

    /// A form in a scrolled web page, with `text` below the visible part, either plain or in a table.
    private func asksBeside(
        _ text: String, inRow: Bool = false, role: String = "AXStaticText", at y: CGFloat = 2000
    ) async -> Bool {
        let below = CGRect(x: 10, y: y, width: 200, height: 30)
        let mac = FakeMac()
            .add("page", AXNode(role: "AXWebArea", frame: CGRect(x: 0, y: 0, width: 1000, height: 3000)))
            .add("b", button("Confirm"), to: "page")
        if inRow { mac.add("row", AXNode(role: "AXRow", frame: below), to: "page") }
        mac.add("t", AXNode(role: role, title: text, frame: below), to: inRow ? "row" : "page")
        let user = TestUser { _ in false }
        let pilot = LiveTaskPilot(
            mac, user: user, judge: { _, _ in nil }, orderJudge: { _, _, _, _ in true }, mode: { .auto })
        let tools = pilot.tools(.standard, for: "Confirm it")
        _ = await tools.run(.look)
        _ = await tools.run(.click(.element("e1"), .single))
        #expect(mac[\.pressed].isEmpty == (user.confirmations.count == 1))
        return !user.confirmations.isEmpty
    }

    @Test(arguments: [true, false]) func aPriceBelowTheVisiblePartAsks(inRow: Bool) async {
        #expect(await asksBeside("Total 89,00 €", inRow: inRow))
        #expect(await asksBeside("Bestellung abschließen", inRow: inRow))
        #expect(await !asksBeside("Imprint and contact", inRow: inRow), "a long page alone is no reason")
    }

    @Test(arguments: ["AXStaticText", "AXLink", "AXRadioButton"]) func aPriceAsksWhereverItIs(role: String) async {
        #expect(await asksBeside("Total 89,00 €", role: role), "below the visible part")
        #expect(await asksBeside("Total 89,00 €", role: role, at: 300), "visible")
        #expect(await !asksBeside("Imprint", role: role))
    }

    @Test func passwordsAndCommandLinesStayOffLimits() async {
        let mac = FakeMac().add("p", AXNode(role: "AXTextField", subrole: "AXSecureTextField", title: "Password"))
        let tools = LiveTaskPilot(mac, user: TestUser { _ in true }, mode: { .full }).tools
        _ = await tools.run(.look)
        #expect(await tools.run(.type("secret", into: .element("e1"))).outcome != .done)
        #expect(mac.typedText.isEmpty)
        #expect(await tools.run(.openApp("Terminal")).outcome != .done)
    }

    /// Earlier orders in the same conversation are no order for this one.
    @Test func onlyTheNewestRequestCountsAsAnOrder() async throws {
        let mac = FakeMac().add("b", button("Send"))
        let orders = Mutex<[String]>([])
        let pilot = LiveTaskPilot(
            mac, user: TestUser { _ in false }, judge: { _, _ in nil },
            orderJudge: { _, _, _, order in
                orders.withLock { $0.append(order) }
                return false
            }, mode: { .auto })
        let turn = Turn(
            conversation: UUID(), instructions: "",
            messages: [Message(.user, [.text("Send the mail"), .text("[Note from Gallium] x"), .text("Open it")])])
        let model = FakeModelAPI(replies: [
            [.toolRequest(ToolRequest(id: "1", name: "click", arguments: #"{"element":"e1"}"#))], [.text("ok")],
            [.text("ok")],
        ])
        for try await _ in pilot.run(turn, on: .api(model)) {}
        #expect(orders.withLock { $0 } == ["Open it"])
    }
}
