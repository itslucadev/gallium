import Core

/// Whole sentences that mean one key. Only what can be taken back or loses nothing.
enum SpokenShortcuts {
    private struct Shortcut {
        enum Place {
            case anywhere, browser, elsewhere
            /// Where the cursor is in a text field.
            case field
            /// In a browser, but not while somebody writes: the key moves the cursor there.
            case page
        }

        let keys: String
        var place = Place.anywhere
        /// Without the words in `fillers`.
        let phrases: Set<String>
    }

    private static let shortcuts = [
        Shortcut(
            keys: "cmd+t", place: .browser,
            phrases: [
                "neuer tab", "neuen tab", "new tab", "öffne neuen tab", "mach neuen tab auf", "neuen tab öffnen",
                "neuen tab aufmachen", "open new tab",
            ]),
        Shortcut(
            keys: "cmd+w", place: .browser,
            phrases: [
                "tab schließen", "tab zumachen", "schließ tab", "schließe tab", "schliess tab", "schliesse tab",
                "mach tab zu", "close tab",
            ]),
        // In a browser this key closes only the tab.
        Shortcut(
            keys: "cmd+w", place: .elsewhere,
            phrases: [
                "fenster schließen", "fenster zumachen", "schließ fenster", "schließe fenster", "schliess fenster",
                "schliesse fenster", "mach fenster zu", "close window",
            ]),
        Shortcut(
            keys: "cmd+shift+t", place: .browser,
            phrases: [
                "letzten tab wieder öffnen", "tab wieder öffnen", "öffne letzten tab wieder", "tab wiederherstellen",
                "letzten tab wiederherstellen", "reopen tab", "reopen last tab", "reopen closed tab",
            ]),
        Shortcut(
            keys: "ctrl+tab", place: .browser,
            phrases: ["nächster tab", "nächsten tab", "zum nächsten tab", "next tab", "go to next tab"]),
        Shortcut(
            keys: "ctrl+shift+tab", place: .browser,
            phrases: [
                "vorheriger tab", "vorherigen tab", "zum vorherigen tab", "previous tab", "go to previous tab",
            ]),
        Shortcut(
            keys: "cmd+r", place: .browser,
            phrases: [
                "neu laden", "seite neu laden", "lade seite neu", "lad seite neu", "seite aktualisieren",
                "aktualisiere seite", "reload", "reload page", "refresh", "refresh page",
            ]),
        // Command and a bracket would need other keys on a German keyboard.
        Shortcut(
            keys: "cmd+left", place: .page,
            phrases: [
                "zurück", "geh zurück", "gehe zurück", "seite zurück", "geh seite zurück", "zur vorherigen seite",
                "go back", "back", "go back page", "previous page",
            ]),
        Shortcut(
            keys: "cmd+right", place: .page,
            phrases: ["seite vor", "geh seite vor", "geh vorwärts", "go forward", "go forward page"]),
        Shortcut(
            keys: "cmd++", place: .browser, phrases: ["zoom in", "zoom rein", "zoome rein", "reinzoomen"]),
        Shortcut(
            keys: "cmd+-", place: .browser, phrases: ["zoom out", "zoom raus", "zoome raus", "rauszoomen"]),
        Shortcut(
            keys: "end",
            phrases: [
                "ganz nach unten", "scroll ganz nach unten", "scrolle ganz nach unten", "ganz nach unten scrollen",
                "scroll ganz runter", "scrolle ganz runter", "scroll to bottom", "scroll all way down",
            ]),
        Shortcut(
            keys: "home",
            phrases: [
                "ganz nach oben", "scroll ganz nach oben", "scrolle ganz nach oben", "ganz nach oben scrollen",
                "scroll ganz hoch", "scrolle ganz hoch", "scroll to top", "scroll all way up",
            ]),
        Shortcut(
            keys: "cmd+m",
            phrases: ["fenster minimieren", "minimiere fenster", "minimier fenster", "minimize window"]),
        Shortcut(
            keys: "cmd+z",
            phrases: [
                "rückgängig", "rückgängig machen", "mach rückgängig", "mache rückgängig", "mach es rückgängig", "undo",
                "undo that", "undo it",
            ]),
        Shortcut(keys: "cmd+shift+z", phrases: ["redo", "redo that", "redo it"]),
        Shortcut(
            keys: "cmd+a",
            phrases: [
                "alles markieren", "markiere alles", "markier alles", "alles auswählen", "wähle alles aus",
                "wähl alles aus", "select all", "select everything",
            ]),
        Shortcut(
            keys: "cmd+v", place: .field,
            phrases: ["einfügen", "füge ein", "füg ein", "füg es ein", "paste", "paste it", "paste that", "paste here"]),
    ]
    private static let fillers: Set = [
        "den", "die", "das", "diesen", "diese", "dieses", "einen", "eine", "the", "this", "a", "mal", "bitte", "please",
    ]
    private static let questions = ["kannst du ", "can you ", "could you "]

    /// The key for a sentence in lower case without punctuation around it. Nil if it has no use on this screen.
    static func call(for sentence: String, on screen: ScreenView?) -> ToolCall? {
        guard let screen, let app = screen.frontApp else { return nil }
        let start = questions.first(where: sentence.hasPrefix)?.count ?? 0
        let phrase = sentence.dropFirst(start).split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { !fillers.contains($0) }.joined(separator: " ")
        let isBrowser = StepReader.isBrowser(app)
        let shortcut = shortcuts.first { shortcut in
            guard shortcut.phrases.contains(phrase) else { return false }
            return switch shortcut.place {
            case .anywhere: true
            case .browser: isBrowser
            case .elsewhere: !isBrowser
            case .field: screen.cursor != nil
            case .page: isBrowser && screen.cursor == nil
            }
        }
        return shortcut.map { .press($0.keys) }
    }
}
