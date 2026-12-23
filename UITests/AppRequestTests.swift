import AppKit
import XCTest

/// The app as a whole: from a typed request to the answer, and a clean end.
final class AppRequestTests: PilotTestCase {
    private static let bundleID = "app.getgallium.Gallium"

    private var instances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).filter { !$0.isTerminated }
    }

    func testATypedRequestIsAnswered() throws {
        try launch(script: [])
        request("What can you do?")
        waitForAnswer()
    }

    func testQuitFromTheMenuLeavesNothingBehind() throws {
        try launch(script: [])
        gallium.statusItems.firstMatch.click()
        gallium.menuItems["menu.quit"].click()
        XCTAssertTrue(gallium.wait(for: .notRunning, timeout: 10))
        XCTAssertTrue(instances.isEmpty)
    }

    func testASecondInstanceEndsItself() async throws {
        try launch(script: [])
        XCTAssertTrue(element(Control.input).waitForExistence(timeout: 10))
        let first = try XCTUnwrap(instances.first)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["-AppleLanguages", "(en)", "-skipOnboarding", "YES"]
        let second = try await NSWorkspace.shared.openApplication(
            at: try XCTUnwrap(first.bundleURL), configuration: configuration)
        XCTAssertNotEqual(first.processIdentifier, second.processIdentifier)
        // It waits a few seconds, in case the first one is just quitting.
        for _ in 0..<30 where !second.isTerminated { try await Task.sleep(for: .milliseconds(500)) }
        XCTAssertTrue(second.isTerminated)
        XCTAssertFalse(first.isTerminated)
    }
}
