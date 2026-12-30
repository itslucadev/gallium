/// What the system voices say. Written for this check, not taken from anybody's requests.
struct SpokenCase: Sendable {
    enum Group: String, CaseIterable, Sendable {
        case shortGerman, shortEnglish, names, mixed, long
    }

    let group: Group
    let isGerman: Bool
    let text: String

    var voices: [String] {
        isGerman ? ["Anna", "Flo (German (Germany))", "Reed (German (Germany))"] : ["Samantha", "Daniel", "Moira"]
    }

    static let all: [SpokenCase] =
        [
            "Öffne Safari", "Scroll nach unten", "Neuer Tab", "Geh zurück", "Stopp", "Ja", "Nein", "Weiter",
            "Schließ das Fenster", "Mach das zu", "Klick auf Senden", "Öffne den Kalender", "Nach oben", "Such danach",
            "Lies das vor", "Rückgängig",
        ].map { SpokenCase(group: .shortGerman, isGerman: true, text: $0) }
        + [
            "Open Safari", "Scroll down", "New tab", "Go back", "Stop", "Yes", "No", "Continue", "Close the window",
            "Click send", "Open the calendar", "Undo that",
        ].map { SpokenCase(group: .shortEnglish, isGerman: false, text: $0) }
        + [
            "Öffne GitHub und zeig mir die Pull Requests", "Geh auf YouTube und such nach Klaviermusik",
            "Öffne Figma und danach Linear", "Schreib in Slack eine Nachricht an Jonas", "Mach Spotify auf",
            "Öffne Notion", "Geh auf Kleinanzeigen und such nach einem Fahrrad", "Wechsel zu Xcode",
        ].map { SpokenCase(group: .names, isGerman: true, text: $0) }
        + [
            "Open GitHub and show me the pull requests", "Switch to Xcode", "Open Notion and then Linear",
            "Search for piano music on YouTube",
        ].map { SpokenCase(group: .names, isGerman: false, text: $0) }
        + [
            "Klick auf Download und dann auf Settings", "Mach einen Screenshot vom Dashboard",
            "Öffne den Branch und starte den Build", "Schreib ein Update in den Channel",
            "Zeig mir das Feedback zum neuen Feature",
        ].map { SpokenCase(group: .mixed, isGerman: true, text: $0) }
        + [
            "Öffne bitte den Kalender und zeig mir die nächste Woche",
            "Such im Internet nach einem Rezept für Kartoffelsuppe und lies mir die Zutaten vor",
            "Schreib meiner Schwester, dass ich heute eine halbe Stunde später komme",
        ].map { SpokenCase(group: .long, isGerman: true, text: $0) }
        + [
            "Please open the calendar and show me the next week",
            "Write to my sister that I will be half an hour late today",
        ].map { SpokenCase(group: .long, isGerman: false, text: $0) }
}
