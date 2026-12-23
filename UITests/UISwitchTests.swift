import XCTest

/// The two switches and the pill in the real app. Needs a free Mac: it moves the pointer.
@MainActor
final class UISwitchTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-skipOnboarding", "YES"]
        app.launch()
    }

    override func tearDown() async throws { app.terminate() }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The switches are there only while the pointer is over the orb.
    @discardableResult
    private func open(_ identifier: String) -> XCUIElement {
        let orb = element("pill.orb")
        XCTAssertTrue(orb.waitForExistence(timeout: 10))
        orb.hover()
        let control = element(identifier)
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        return control
    }

    func testTheSwitchesAppearOnlyUnderThePointer() {
        let microphone = open("pill.microphone")
        element("pill.orb").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 300)).hover()
        XCTAssertTrue(microphone.waitForNonExistence(timeout: 5))
    }

    private func waitFor(_ value: String, of identifier: String) {
        let matches = expectation(
            for: NSPredicate(format: "value == %@", value), evaluatedWith: element(identifier))
        wait(for: [matches], timeout: 5)
    }

    func testBothSwitchesAgreeWithTheMenuAndSurviveARestart() {
        for (pill, menu) in [("pill.microphone", "menu.micOff"), ("pill.voice", "menu.voiceOff")] {
            let control = open(pill)
            let before = control.value as? String ?? ""
            let after = before == "On" ? "Off" : "On"
            control.click()
            waitFor(after, of: pill)

            app.statusItems.firstMatch.click()
            let item = app.menuItems[menu]
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])

            app.terminate()
            app.launch()
            open(pill)
            waitFor(after, of: pill)

            // Back through the menu, so that the pill has to follow.
            app.statusItems.firstMatch.click()
            app.menuItems[menu].click()
            open(pill)
            waitFor(before, of: pill)
        }
    }

    func testTheShortcutsWorkInAnotherApp() {
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        let before = open("pill.voice").value as? String ?? ""
        finder.typeKey("v", modifierFlags: [.control, .option])
        waitFor(before == "On" ? "Off" : "On", of: "pill.voice")
        finder.typeKey("v", modifierFlags: [.control, .option])
        waitFor(before, of: "pill.voice")
    }

    /// Gallium types into the app in front, so the pill must give the keyboard back as soon as a request is sent.
    func testTheKeyboardGoesBackAfterARequest() {
        let editor = XCUIApplication(bundleIdentifier: "com.apple.TextEdit")
        editor.launch()
        editor.typeKey("n", modifierFlags: .command)
        let orb = element("pill.orb")
        XCTAssertTrue(orb.waitForExistence(timeout: 10))
        orb.click()
        let input = element("pill.input")
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.typeText("Hello\r")
        XCTAssertEqual(editor.state, .runningForeground)
        editor.typeText("still here")
        let text = editor.textViews.firstMatch
        XCTAssertTrue((text.value as? String ?? "").contains("still here"))
        editor.terminate()
    }
}
