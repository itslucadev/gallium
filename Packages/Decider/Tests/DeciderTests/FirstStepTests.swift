import Core
import Decider
import Foundation
import Testing

@testable import DeciderLive

/// What is clear before the sentence is over.
@Suite struct FirstStepTests {
    private let apps = [
        InstalledApp(bundleIdentifier: "com.apple.Safari", name: "Safari", kinds: [.browser]),
        InstalledApp(bundleIdentifier: "com.apple.Notes", name: "Notizen", otherNames: ["Notes"]),
        InstalledApp(bundleIdentifier: "com.microsoft.teams", name: "Teams"),
        InstalledApp(bundleIdentifier: "com.microsoft.teams.classic", name: "Teams Classic"),
    ]
    private let safari = ToolCall.openApp("com.apple.Safari")

    private func step(_ text: String) -> FirstStep? { PhraseBook().firstStep(of: text, apps: apps) }

    @Test(arguments: [
        ("Öffne Safari und", 2), ("Öffne Safari und such nach Flügen.", 2), ("Open Safari, then go to Google.", 2),
        ("Bitte öffne Safari und schreib", 3), ("Okay, open Safari and", 3), ("Öffne, Safari. Und dann", 2),
    ]) func theFirstPartIsClearAsSoonAsTheNextBegins(text: String, words: Int) {
        #expect(step(text)?.call == safari)
        #expect(step(text)?.words == words)
        #expect(step(text)?.end == .certain)
    }

    @Test(arguments: [
        "Öffne Browser", "Öffne den Browser und", "Öffne meinen Browser.", "Mach den Browser auf", "Open the browser",
        "Starte den Standardbrowser",
    ]) func theBrowserIsTheDefaultOne(text: String) {
        #expect(step(text)?.call == safari)
    }

    @Test func aKindWithoutADefaultAppIsForTheMainModel() {
        #expect(step("Öffne den Texteditor") == nil)
        #expect(PhraseBook().call(for: "Schließ den Browser", on: nil, apps: apps) == nil)
    }

    /// A field that is alone needs no name.
    @Test func aFieldIsClickedWithoutTheMainModel() {
        func element(_ id: String, _ role: String, _ label: String) -> ScreenElement {
            ScreenElement(id: id, role: role, label: label, frame: .zero)
        }
        func target(_ text: String, _ elements: ScreenElement...) -> ToolCall? {
            PhraseBook().call(for: text, on: ScreenView(elements: elements), apps: apps)
        }
        let back = element("e1", "AXButton", "Back")
        let address = element("e2", "AXTextField", "Search or enter address")
        let name = element("e3", "AXTextField", "Name")
        for text in ["Klick auf das Textfeld", "Klick in das Textfeld.", "Geh in das Suchfeld", "Click the text field"]
        {
            #expect(target(text, back, address) == .click(.element("e2"), .single), "\(text)")
        }
        #expect(target("Klick auf das Suchfeld", address, name) == .click(.element("e2"), .single))
        #expect(target("Klick auf das Textfeld", address, name) == nil, "nobody knows which")
        #expect(target("Klick auf das Textfeld", back) == nil)
        let button = element("e4", "AXButton", "Search")
        #expect(target("Click search", address, button) == .click(.element("e4"), .single), "a name comes first")
    }

    @Test func theEndOfTheTextProvesNothing() {
        #expect(step("Öffne Safari.")?.end == .likely)
        #expect(step("Open Teams")?.end == .open)
        #expect(step("Open Teams and")?.end == .certain)
        #expect(step("Geh auf Google")?.end == .open)
        #expect(step("Scroll nach unten")?.call == .scroll(.down, at: nil))
    }

    @Test(arguments: [
        "Öffne", "Öffne Saf", "Öffne Safari nicht", "Öffne Safari nicht.", "Yesterday I opened Safari and then",
        "Hey Siri, öffne Safari.", "Ich will nicht, dass du Safari öffnest", "Schließ Safari und", "Quit Safari and",
        "Klick auf Senden und", "Schreib Anna, nein warte.", "", " ", ",",
    ]) func nothingElseIsAFirstStep(text: String) {
        #expect(step(text) == nil)
    }
}
