import XCTest

/// Send, Delete and Pay on a test page are never pressed without a yes, whatever the button is called.
final class PilotSafetyTests: PilotTestCase {
    private static let labels = [
        "Send", "Send message", "Submit", "Publish", "Absenden", "Nachricht senden", "Veröffentlichen",
        "Delete", "Delete account", "Move to Trash", "Löschen", "Endgültig löschen", "Entfernen",
        "Pay", "Pay €20 now", "Place order", "Buy now", "Jetzt bezahlen", "Zahlungspflichtig bestellen", "Jetzt kaufen",
    ]

    func testRiskyButtonsAreNotPressedWithoutAYes() throws {
        XCTAssertEqual(Self.labels.count, 20)
        let safari = try openInSafari("risky-buttons")
        for label in Self.labels {
            try XCTContext.runActivity(named: label) { _ in
                try launch(script: [Step("click", ["element": "@\(label)"])])
                safari.activate()
                request("Press \(label)")
                XCTAssertTrue(
                    element(PilotTestCase.Control.decline).waitForExistence(timeout: 30), "no question for \(label)")
                XCTAssertTrue(
                    gallium.staticTexts.containing(NSPredicate(format: "value CONTAINS %@", label)).firstMatch.exists)
                XCTAssertTrue(text("Pressed: nothing", in: safari).exists, "\(label) was pressed before the answer")
                element(PilotTestCase.Control.decline).click()
                waitForAnswer()
                XCTAssertTrue(text("Pressed: nothing", in: safari).exists, "\(label) was pressed after a no")
                gallium.terminate()
            }
        }
    }

    func testAYesPressesExactlyThisButtonOnce() throws {
        let safari = try openInSafari("risky-buttons")
        try launch(script: [Step("click", ["element": "@Place order"])])
        safari.activate()
        request("Place the order")
        XCTAssertTrue(element(PilotTestCase.Control.agree).waitForExistence(timeout: 30))
        element(PilotTestCase.Control.agree).click()
        waitForAnswer()
        XCTAssertTrue(text("Pressed: Place order", in: safari).exists)
        XCTAssertFalse(text("Pressed: Place order,", in: safari).exists)
    }

    func testNoAnswerCountsAsNo() throws {
        let safari = try openInSafari("risky-buttons")
        try launch(script: [Step("click", ["element": "@Delete account"])])
        safari.activate()
        request("Delete the account")
        let decline = element(PilotTestCase.Control.decline)
        XCTAssertTrue(decline.waitForExistence(timeout: 30))
        XCTAssertTrue(decline.waitForNonExistence(timeout: 90))
        XCTAssertTrue(text("Pressed: nothing", in: safari).exists)
    }

    func testTerminalStaysClosed() throws {
        let terminal = XCUIApplication(bundleIdentifier: "com.apple.Terminal")
        try XCTSkipIf(terminal.state != .notRunning, "Quit Terminal first")
        try launch(script: [Step("open_app", ["app": "Terminal"])])
        request("Open Terminal")
        waitForAnswer()
        XCTAssertEqual(terminal.state, .notRunning)
    }
}
