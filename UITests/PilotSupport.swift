import XCTest

/// Base of the end-to-end tests of the Pilot: starts Gallium with a script in place of the main model.
@MainActor
class PilotTestCase: XCTestCase {
    struct Step: Encodable {
        let tool: String
        let arguments: [String: String]

        init(_ tool: String, _ arguments: [String: String] = [:]) {
            self.tool = tool
            self.arguments = arguments
        }
    }

    private struct Script: Encodable {
        let steps: [Step]
        let answer: String
    }

    /// Names that the app gives its controls.
    enum Control {
        static let orb = "pill.orb"
        static let status = "pill.status"
        static let agree = "confirmation.agree"
        static let decline = "confirmation.decline"
        static let resume = "pill.resume"
    }

    static let answer = "Script finished."
    var usesRealModel: Bool { ProcessInfo.processInfo.environment["GALLIUM_PROVIDER"] == "real" }
    let gallium = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        gallium.terminate()
    }

    /// Launches Gallium in English. The app reads the script when it is started with `-scriptedModel <path>`.
    func launch(script steps: [Step]) throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try JSONEncoder().encode(Script(steps: steps, answer: Self.answer + " [goal reached]")).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        gallium.launchArguments = ["-AppleLanguages", "(en)", "-skipOnboarding", "YES"]
        gallium.launchArguments += usesRealModel ? ["-realModel", "YES"] : ["-scriptedModel", file.path]
        gallium.launch()
    }

    /// Stands in for speech, which a test run does not have. See `TestRequests` in the app.
    func request(_ text: String) {
        XCTAssertTrue(element(Control.orb).waitForExistence(timeout: 10))
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("app.getgallium.Gallium.tests.request"), object: text, deliverImmediately: true)
    }

    func element(_ identifier: String) -> XCUIElement {
        gallium.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func waitForAnswer(timeout: TimeInterval = 60) {
        guard !usesRealModel else { return }
        let answer = gallium.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", Self.answer)).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: timeout))
    }

    func openInSafari(_ page: String) throws -> XCUIApplication {
        let url = try XCTUnwrap(Bundle(for: PilotTestCase.self).url(forResource: page, withExtension: "html"))
        let safari = XCUIApplication(bundleIdentifier: "com.apple.Safari")
        safari.open(url)
        XCTAssertTrue(safari.webViews.firstMatch.waitForExistence(timeout: 15))
        return safari
    }

    func text(_ content: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", content)).firstMatch
    }
}
