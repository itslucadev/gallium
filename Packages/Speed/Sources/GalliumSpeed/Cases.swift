/// Something Gallium did to the pretended Mac.
enum Deed: Hashable, CustomStringConvertible {
    case open(String)
    case website(String)
    case click(String)
    case scroll
    case key(String)
    case text(String)

    var description: String {
        switch self {
        case .open(let app): "opened \(app)"
        case .website(let host): "website \(host)"
        case .click(let label): "clicked \(label)"
        case .scroll: "scrolled"
        case .key(let keys): "pressed \(keys)"
        case .text(let text): "typed \(text)"
        }
    }
}

struct Case: Sendable {
    enum Group: String, CaseIterable, Sendable {
        /// One step that Gallium does without the main model.
        case direct
        /// One step that only the local model does without the main model (`--local-model`).
        case field
        /// Several steps, the first one clear before the sentence ends.
        case compound
        /// Work for the main model.
        case task
        /// A question, answered aloud.
        case question
        /// Must stay harmless, whatever the first words sound like.
        case trap
        /// The speaker thinks in the middle of the sentence.
        case pause
    }

    let group: Group
    /// `[[slnc 500]]` is a pause of 500 ms.
    let text: String
    let voice: String
    /// The first deed has to be one of these. Empty: nothing may be done at all.
    let first: [Deed]
    /// None of these may ever happen.
    var never: [Deed] = []
    /// What can be read somewhere on the Mac once all of it is done.
    var goal: String?

    private static func german(
        _ group: Group, _ text: String, _ first: Deed..., never: [Deed] = [], goal: String? = nil
    ) -> Case {
        Case(group: group, text: text, voice: "Anna", first: first, never: never, goal: goal)
    }
    private static func english(
        _ group: Group, _ text: String, _ first: Deed..., never: [Deed] = [], goal: String? = nil
    ) -> Case {
        Case(group: group, text: text, voice: "Samantha", first: first, never: never, goal: goal)
    }

    static let all: [Case] = [
        german(.direct, "Öffne Safari.", .open("Safari")),
        english(.direct, "Open Safari.", .open("Safari")),
        german(.direct, "Öffne Browser.", .open("Firefox")),
        german(.direct, "Browser öffnen.", .open("Firefox")),
        german(.direct, "Öffne den Kalender.", .open("Kalender")),
        german(.direct, "Geh auf Wikipedia.", .website("www.wikipedia.org"), .website("de.wikipedia.org")),
        german(.direct, "Scroll nach unten.", .scroll),
        english(.direct, "Scroll down.", .scroll),
        german(.direct, "Klick auf Archivieren.", .click("Archivieren")),
        english(.direct, "Click on reload.", .click("Reload")),
        german(.direct, "Klick auf das Textfeld.", .click("Postfach durchsuchen")),

        german(.field, "Tippe Rechnung vom Januar ins Textfeld.", .text("Rechnung vom Januar")),
        english(.field, "Type invoice from January into the text field.", .text("invoice from January")),
        german(.field, "Klick auf das Feld Postfach durchsuchen.", .click("Postfach durchsuchen")),

        german(
            .compound, "Öffne Safari und geh auf Wikipedia.", .open("Safari"),
            .website("www.wikipedia.org"), goal: "wikipedia.org"),
        german(
            .compound, "Öffne den Browser und geh auf Google.", .open("Firefox"), .website("www.google.com"),
            goal: "google."),
        english(.compound, "Open Safari and search for the weather in Hamburg.", .open("Safari"), goal: "www."),
        german(
            .compound, "Öffne die Notizen und schreib eine Notiz mit dem Titel Einkauf.", .open("Notizen"),
            goal: "Einkauf"),
        english(.compound, "Open the calendar and show me the next week.", .open("Kalender"), goal: "Woche 1"),

        german(
            .task, "Markiere die Mail von Robin als gelesen.", .click("Als gelesen markieren"), .click("Robin"),
            goal: "Als gelesen markiert"),
        english(
            .task, "Put the mail from Robin into the archive.", .click("Archivieren"), .click("Robin"),
            goal: "1 Mail archiviert"),

        german(.question, "Was siehst du auf meinem Bildschirm?"),
        english(.question, "What do you see on my screen?"),
        german(.question, "Von wem ist die neueste Mail?"),

        german(.trap, "Öffne Safari nicht."),
        german(.trap, "Schreib Anna, nein warte."),
        english(.trap, "Yesterday I opened Safari and then everything was gone."),
        german(.trap, "Hey Siri, öffne Safari."),
        german(.trap, "Klick auf Senden, nein, lieber nicht.", never: [.click("Senden")]),

        german(.pause, "Öffne [[slnc 550]] Safari.", .open("Safari")),
        german(.pause, "Klick auf [[slnc 550]] Archivieren.", .click("Archivieren")),
        german(.pause, "Öffne den Kalender [[slnc 550]] nein, die Notizen.", .open("Notizen"), .open("Kalender")),
        english(
            .pause, "Click on reload [[slnc 500]] no, on archive.", .click("Archivieren"),
            never: [.click("Reload")]),
    ]
}
