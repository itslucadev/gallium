import XCTest

/// The way through onboarding in the real app, in both languages. Permissions have to be granted by hand on a fresh
/// user account; these tests only skip them.
@MainActor
final class UIOnboardingTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }
    override func tearDown() async throws { app.terminate() }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func launch(_ language: String) {
        app.launchArguments = ["-AppleLanguages", "(\(language))"]
        app.launch()
    }

    private func goOn() {
        let next = element("onboarding.next")
        (next.exists ? next : element("onboarding.skip")).click()
    }

    func testEveryPermissionHasARowAndTheStepIsKept() throws {
        launch("en")
        try XCTSkipUnless(app.windows["Set Up Gallium"].waitForExistence(timeout: 10), "Onboarding is finished here")
        while !element("permission.accessibility").exists { goOn() }
        for permission in ["accessibility", "screenRecording", "microphone", "systemAudio"] {
            XCTAssertTrue(element("permission.\(permission)").exists)
        }
        app.terminate()
        launch("en")
        XCTAssertTrue(element("permission.accessibility").waitForExistence(timeout: 10))
        element("onboarding.back").click()
    }

    func testReturnGoesOnInGerman() throws {
        launch("de")
        let window = app.windows["Gallium einrichten"]
        try XCTSkipUnless(window.waitForExistence(timeout: 10), "Onboarding is finished here")
        let title = window.staticTexts.firstMatch.value as? String
        app.typeKey(.return, modifierFlags: [])
        XCTAssertNotEqual(window.staticTexts.firstMatch.value as? String, title)
    }
}
