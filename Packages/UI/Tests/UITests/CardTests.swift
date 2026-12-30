import AppKit
import Core
import Foundation
import Session
import SwiftUI
import Testing

@testable import UI

struct ShownTargetTests {
    @Test(arguments: [
        ("Send", "Send"), ("  Pay\n\n€20 ", "Pay €20"), ("Löschen", "Löschen"),
        // A character that reverses the direction could make "Cancel" out of something else.
        ("Pay\u{202E}lecnaC", "Pay\u{FFFD}lecnaC"), ("Se\u{200B}nd", "Se\u{FFFD}nd"), ("a\u{0007}b", "a\u{FFFD}b"),
        // Invisible, although they are no control characters.
        ("a\u{200D}b", "a\u{FFFD}b"), ("a\u{3164}b", "a\u{FFFD}b"), ("a\u{034F}b", "a\u{FFFD}b"),
        ("a\u{2800}b", "a\u{FFFD}b"), ("a\u{E0061}b", "a\u{FFFD}b"), ("1\u{FE0F}", "1\u{FFFD}"),
        // Emoji stay whole.
        ("❤\u{FE0F}", "❤\u{FE0F}"), ("👩\u{200D}💻", "👩\u{200D}💻"),
        ("🏳\u{FE0F}\u{200D}🌈", "🏳\u{FE0F}\u{200D}🌈"),
    ])
    func nothingInvisibleIsHidden(_ target: String, _ shown: String) {
        #expect(ShownTarget.text(target) == shown)
    }
}

@MainActor
struct DeviceButtonTests {
    private func button(armed: Date = .distantPast, isTrusted: Bool = true) -> (DeviceButtonView, Presses) {
        let view = DeviceButtonView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        let presses = Presses()
        view.armed = armed
        view.isTrusted = { _ in isTrusted }
        view.action = { presses.count += 1 }
        return (view, presses)
    }

    private final class Presses { var count = 0 }

    private func event(_ type: NSEvent.EventType, x: CGFloat = 50) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: 20), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    @Test func aClickCounts() throws {
        let (view, presses) = button()
        view.mouseDown(with: try event(.leftMouseDown))
        #expect(presses.count == 0)
        view.mouseUp(with: try event(.leftMouseUp))
        #expect(presses.count == 1)
    }

    @Test func lettingGoOutsideDoesNotCount() throws {
        let (view, presses) = button()
        view.mouseDown(with: try event(.leftMouseDown))
        view.mouseUp(with: try event(.leftMouseUp, x: 300))
        #expect(presses.count == 0)
    }

    @Test func clicksFromProgramsAndEarlyClicksDoNotCount() throws {
        for (view, presses) in [button(isTrusted: false), button(armed: .distantFuture)] {
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseUp(with: try event(.leftMouseUp))
            #expect(presses.count == 0)
        }
    }

    @Test func accessibilityAndTheKeyboardCannotPressIt() {
        let (view, presses) = button()
        #expect(!view.accessibilityPerformPress())
        #expect(!view.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityPerformPress)))
        #expect(!view.acceptsFirstResponder)
        #expect(presses.count == 0)
    }

    /// The event is made but never posted.
    @Test func anEventMadeByAProgramIsRecognized() throws {
        let event = try #require(
            CGEvent(
                mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .leftMouseDown,
                mouseCursorPosition: .zero, mouseButton: .left))
        #expect(!InputOrigin.isDevice(event))
        #expect(!InputOrigin.isDevice(nil))
    }
}

struct MarkdownTests {
    private func plain(_ source: String) -> [String] {
        MarkdownBlock.parse(source).map { String($0.text.characters) }
    }

    @Test func blocksAreTold() {
        let blocks = MarkdownBlock.parse(
            """
            # Title

            Some **bold** text.

            1. one
            2. two
               - inner

            > quote

            ```
            let a = 1
            ```
            """)
        #expect(
            blocks.map(\.kind) == [
                .heading(1), .paragraph, .item(mark: "1.", depth: 0), .item(mark: "2.", depth: 0),
                .item(mark: "•", depth: 1), .quote, .code,
            ])
        #expect(String(blocks[1].text.characters) == "Some bold text.")
        #expect(String(blocks[6].text.characters) == "let a = 1")
    }

    @Test func plainTextAndHalfAnAnswerStayReadable() {
        #expect(plain("Just a sentence.") == ["Just a sentence."])
        #expect(plain("This is **not fini") == ["This is **not fini"])
        #expect(plain("").isEmpty)
    }

    @Test func aTableKeepsItsRows() {
        let blocks = MarkdownBlock.parse("| a | b |\n| - | - |\n| 1 | 2 |")
        #expect(blocks.map(\.kind) == [.row(isHeader: true), .row(isHeader: false)])
        #expect(plain("| a | b |\n| - | - |\n| 1 | 2 |") == ["a\u{2003}b", "1\u{2003}2"])
    }

    @Test func nothingIsLoadedAndOnlyWebLinksCanBeClicked() {
        let blocks = MarkdownBlock.parse(
            "![x](https://example.com/spy.png) [web](https://example.com) [file](file:///etc/passwd) [app](foo://bar)")
        let links = blocks.flatMap { $0.text.runs.compactMap(\.link) }
        #expect(links == [URL(string: "https://example.com")!])
        #expect(!blocks.contains { $0.text.runs.contains { $0.imageURL != nil } })
    }
}
