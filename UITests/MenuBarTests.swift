import XCTest

/// Drives the real app, so it needs a free Mac: it moves the pointer.
@MainActor
final class MenuBarTests: XCTestCase {
    func testMenuAndAboutWindowInEnglish() {
        checkMenu(language: "en", about: "About Gallium", quit: "Quit Gallium")
    }

    func testMenuAndAboutWindowInGerman() {
        checkMenu(language: "de", about: "Über Gallium", quit: "Gallium beenden")
    }

    private func checkMenu(language: String, about: String, quit: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))"]
        app.launch()
        let item = app.statusItems.firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))

        item.click()
        app.menuItems[about].click()
        XCTAssertTrue(app.windows[about].waitForExistence(timeout: 5))
        XCTAssertTrue(app.windows[about].popUpButtons["about.licenses"].exists)

        item.click()
        app.menuItems[quit].click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
    }
}
