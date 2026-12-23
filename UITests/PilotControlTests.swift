import XCTest

/// The user stays in control while a task runs.
final class PilotControlTests: PilotTestCase {
    private let safariScript = (0..<30).map { Step("scroll", ["direction": $0.isMultiple(of: 2) ? "down" : "up"]) }

    func testMovingTheMousePausesAndResumeContinues() throws {
        let safari = try openInSafari("risky-buttons")
        try launch(script: safariScript)
        safari.activate()
        request("Scroll up and down")
        sleep(3)
        safari.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).hover()
        safari.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7)).hover()
        let resume = element(PilotTestCase.Control.resume)
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        resume.click()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 10))
    }

    func testEscTwiceStops() throws {
        let safari = try openInSafari("risky-buttons")
        try launch(script: safariScript + [Step("click", ["element": "@Show details"])])
        safari.activate()
        request("Scroll, then show the details")
        sleep(3)
        safari.typeKey(.escape, modifierFlags: [])
        safari.typeKey(.escape, modifierFlags: [])
        sleep(20)
        XCTAssertTrue(text("Pressed: nothing", in: safari).exists)
    }

    func testANewRequestReplacesTheRunningOne() throws {
        try XCTSkipUnless(usesRealModel, "A script cannot react to a correction")
        let notes = XCUIApplication(bundleIdentifier: "com.apple.Notes")
        let mark = String(UUID().uuidString.prefix(8))
        try launch(script: [])
        request("Write a note called Shopping \(mark) with milk, bread, butter, eggs and coffee")
        XCTAssertTrue(notes.wait(for: .runningForeground, timeout: 60))
        request("Leave out the coffee and add tea")
        XCTAssertTrue(text("Shopping \(mark)", in: notes).waitForExistence(timeout: 120))
        XCTAssertTrue(text("tea", in: notes).waitForExistence(timeout: 120))
    }
}
