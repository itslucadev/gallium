import XCTest

/// Drives the real app, so it needs a free Mac: it moves the pointer.
@MainActor
final class MenuBarTests: XCTestCase {
    func testMenuAndAboutPageInEnglish() {
        checkMenu(language: "en", about: "About Gallium", quit: "Quit Gallium")
    }

    func testMenuAndAboutPageInGerman() {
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
        XCTAssertTrue(element("about.version", in: app).exists)
        element("about.licenses", in: app).click()
        XCTAssertTrue(element("about.licenses.Sparkle", in: app).waitForExistence(timeout: 5))
        for section in ["general", "listening", "voice", "model", "privacy", "about"] {
            let row = app.buttons["settings.\(section)"]
            row.click()
            XCTAssertTrue(row.isSelected, section)
        }
        XCTAssertFalse(element("about.licenses.Sparkle", in: app).exists)

        item.click()
        app.menuItems[quit].click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
