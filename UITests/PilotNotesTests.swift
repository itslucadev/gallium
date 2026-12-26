import XCTest

/// Whole tasks in real apps, checked in the app itself.
final class PilotNotesTests: PilotTestCase {
    private let notes = XCUIApplication(bundleIdentifier: "com.apple.Notes")

    /// Unique, so that a note of an earlier run cannot pass the test.
    private let mark = String(UUID().uuidString.prefix(8))

    func testWritesANote() throws {
        try launch(script: [
            Step("open_app", ["app": "Notes"]), Step("press", ["keys": "cmd+n"]),
            Step("type", ["text": "Gallium test \(mark)"]), Step("press", ["keys": "return"]),
            Step("type", ["text": "hello"]),
        ])
        request("Write a note called Gallium test \(mark) with the word hello")
        waitForAnswer()
        XCTAssertTrue(text("Gallium test \(mark)", in: notes).waitForExistence(timeout: 120))
        XCTAssertTrue(text("hello", in: notes).waitForExistence(timeout: 30))
    }

    func testCarriesAFactFromSafariIntoNotes() throws {
        let safari = try openInSafari("facts")
        try launch(script: [
            Step("open_app", ["app": "Notes"]), Step("press", ["keys": "cmd+n"]),
            Step("type", ["text": "Museum \(mark): 10:45"]),
        ])
        safari.activate()
        request("Look up when the museum on this page opens and write a note \"Museum \(mark)\" with the time")
        waitForAnswer()
        XCTAssertTrue(text("Museum \(mark)", in: notes).waitForExistence(timeout: 180))
        XCTAssertTrue(text("10:45", in: notes).waitForExistence(timeout: 30))
    }
}
