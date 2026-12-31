import Core
import Decider
import Foundation
import Testing

@testable import DeciderLive

private let safari = "com.apple.Safari"
private let notes = "com.apple.Notes"

private func call(_ text: String, in app: String? = safari, cursor: String? = nil) -> ToolCall? {
    PhraseBook().call(for: text, on: ScreenView(frontApp: app, cursor: cursor), apps: testApps)
}

@Suite struct FixedRuleTests {
    @Test(arguments: [
        ("Neuer Tab.", "cmd+t"), ("Öffne bitte einen neuen Tab", "cmd+t"), ("Open a new tab", "cmd+t"),
        ("Kannst du bitte einen neuen Tab öffnen?", "cmd+t"), ("Schließ den Tab.", "cmd+w"),
        ("Mach diesen Tab zu", "cmd+w"), ("Close this tab, please", "cmd+w"),
        ("Letzten Tab wieder öffnen", "cmd+shift+t"),
        ("Nächster Tab", "ctrl+tab"), ("Previous tab", "ctrl+shift+tab"), ("Lade die Seite neu", "cmd+r"),
        ("Reload", "cmd+r"), ("Geh zurück", "cmd+left"), ("Go back", "cmd+left"), ("Zoom in", "cmd++"),
        ("Zoom raus", "cmd+-"),
    ]) func browsersHaveKeysOfTheirOwn(text: String, keys: String) {
        #expect(call(text) == .press(keys))
        #expect(call(text, in: notes) == nil)
        #expect(PhraseBook().call(for: text, on: nil, apps: testApps) == nil, "nobody knows what is in front")
    }

    @Test(arguments: [
        ("Scroll ganz nach unten", "end"), ("Scroll to the top", "home"), ("Mach das rückgängig", "cmd+z"),
        ("Undo that", "cmd+z"), ("Markiere alles", "cmd+a"), ("Minimiere das Fenster", "cmd+m"),
    ]) func someKeysAreTheSameEverywhere(text: String, keys: String) {
        #expect(call(text) == .press(keys))
        #expect(call(text, in: notes) == .press(keys))
    }

    @Test func theKeyFitsThePlace() {
        #expect(call("Schließ das Fenster", in: notes) == .press("cmd+w"))
        #expect(call("Schließ das Fenster") == nil, "it would close only the tab")
        #expect(call("Geh zurück", cursor: "e1") == nil, "it would move the cursor")
        #expect(call("Füg das ein", cursor: "e1") == .press("cmd+v"))
        #expect(call("Füg das ein") == nil)
    }

    @Test(arguments: [
        "Neuer Tab nicht", "Schließ nicht den Tab", "Schließ den Tab nicht", "Schließ alle Tabs",
        "Neuer Tab und dann Google",
        "Go back to sleep", "Zurück zu Anna", "Undo the last three", "Ich brauche keinen neuen Tab",
        "Schließ den Tab mit YouTube",
    ]) func anythingMoreIsForAModel(text: String) {
        #expect(call(text) == nil)
    }

    @Test(arguments: [
        ("Such auf Google nach Zügen nach Köln.", "https://www.google.com/search?q=z%C3%BCgen%20nach%20k%C3%B6ln"),
        ("Suche im Internet nach Rock & Roll", "https://www.google.com/search?q=rock%20%26%20roll"),
        ("Search the web for red shoes", "https://www.google.com/search?q=red%20shoes"),
        ("Search for red shoes on Google", "https://www.google.com/search?q=red%20shoes"),
        ("Google mal nach Pizza", "https://www.google.com/search?q=pizza"),
        ("Schau im Internet nach Pizza", "https://www.google.com/search?q=pizza"),
        ("Kannst du such nach Pizza auf Google", "https://www.google.com/search?q=pizza"),
        ("Can you search YouTube for pizza?", "https://www.youtube.com/results?search_query=pizza"),
        ("Such bei YouTube nach Billard", "https://www.youtube.com/results?search_query=billard"),
    ]) func aSearchWithItsPlaceOpensTheResults(text: String, address: String) {
        #expect(call(text, in: notes) == .openURL(URL(string: address)!))
    }

    @Test(arguments: [
        "Such nach dem Angebot für die Küche", "Such auf Google nach Zügen und öffne den ersten",
        "Google, wie spät ist es?",
        "Google wie spät ist es", "Such auf Google nach diesem Fehler", "Search Google for that",
        "Such auf Google nach Zügen, nein, Flügen", "Such auf Google nach", "Such auf Amazon nach Schuhen",
        "Search the web for this error",
    ]) func aSearchThatIsNotClearIsForAModel(text: String) {
        #expect(call(text) == nil)
    }

    /// Half a search would open the wrong results.
    @Test func aSearchWaitsForTheEnd() {
        for text in ["Such auf Google nach Hotels", "Such auf Google nach Hotels und", "Neuer Tab und"] {
            #expect(PhraseBook().firstStep(of: text, apps: testApps) == nil, "\(text)")
        }
    }

    @Test func theModelStillJudgesTheRest() async throws {
        func route(_ text: String, _ answers: Answers) async throws -> Decision.Route {
            try await makeModel(StubTransport(answers)).decide(
                DecisionRequest(text, origin: .speech, screen: ScreenView(frontApp: safari))
            ).route
        }
        let unsure = Answers().with(["simple": 0.3])
        #expect(try await route("Neuer Tab", unsure) == .act(.press("cmd+t")))
        #expect(try await route("Neuer Tab", unsure.with(["for_me": 0.1])) == .ignore)
        #expect(try await route("Neuer Tab", unsure.with(["risky": 0.5])) == .act(.press("cmd+t")))
        #expect(try await route("Neuer Tab", unsure.with(["task": 0.1])) == .act(.press("cmd+t")))
        guard case .askFirst = try await route("Google nach Pizza", unsure.with(["risky": 0.5])) else {
            Issue.record("only keys are known to be harmless")
            return
        }
        let scrolling = Answers().with([:], ["action": ("scroll_down", 1)])
        #expect(try await route("Scroll ganz nach unten", scrolling) == .act(.press("end")))
        #expect(try await route("Google nach Pizza", unsure.with(["other_assistant": 0.9])) == .ignore)
    }
}
