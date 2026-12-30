import Core
import Decider
import DeciderLive
import Foundation
import LocalModel
import LocalModelLive
import Synchronization

/// What the decisions gain and lose with the local model: the same screens and requests with and without it, German and
/// English apart. Downloads the model into the folder that GALLIUM_LOCAL_MODEL names, if it is not there.
struct SmallModel {
    struct Task {
        let text: String
        /// Any of these is right. `more` means that somebody else has to do it, `wait` that it is no request yet.
        let right: Set<String>

        init(_ text: String, _ right: String...) {
            self.text = text
            self.right = Set(right)
        }
    }

    struct Screen {
        let language: String
        var app = "app.Mail"
        let elements: [ScreenElement]
        /// The name of the field with the cursor.
        var field: String
        let tasks: [Task]
    }

    private static let apps = [
        "Safari", "Mail", "Notes", "Calendar", "Music", "Finder", "Messages", "Slack", "Spotify", "Firefox",
    ]

    private static func elements(_ buttons: String, _ fields: String, _ rows: String) -> [ScreenElement] {
        let all =
            buttons.split(separator: ",").map { ("AXButton", $0) }
            + fields.split(separator: ",").map { ("AXTextField", $0) }
            + rows.split(separator: ",").map { ("AXRow", $0) }
        return all.enumerated().map { index, one in
            ScreenElement(
                id: "\(index + 1)", role: one.0, label: one.1.trimmingCharacters(in: .whitespaces),
                frame: CGRect(x: 20, y: 20 + index * 16, width: 120, height: 14))
        }
    }

    static let screens = [
        Screen(
            language: "English",
            elements: elements(
                "Archive, Reload, Send, Mark as read, New message, Reply, Reply all, Forward, Print, Move to trash, Snooze, "
                    + "Add star, Settings, Help, Back, Next, Previous, Attach file, Bold, Italic, Insert link, Discard draft, "
                    + "Filter, Sort by date, Select all",
                "Search, To, Subject, Message",
                "Inbox, Drafts, Sent, Spam, Trash, All mail, Robin: Minutes from Tuesday, Kim: Offer for the kitchen, "
                    + "Railway: Your trip to Hamburg, Sascha: Pictures of the weekend"), field: "Message",
            tasks: [
                Task("click archive", "click Archive"), Task("reload the page", "click Reload", "press cmd+r"),
                Task("click on reply", "click Reply"), Task("press the forward button", "click Forward"),
                Task("mark it as read", "click Mark as read"), Task("snooze this", "click Snooze"),
                Task("go to drafts", "click Drafts"), Task("show me the sent mails", "click Sent"),
                Task("open the mail from Robin", "click Robin: Minutes from Tuesday"),
                Task("open the pictures of the weekend", "click Sascha: Pictures of the weekend"),
                Task("open Safari", "open Safari"), Task("open the calendar", "open Calendar"),
                Task("switch to Slack", "open Slack"),
                Task("start Spotify please", "open Spotify"), Task("scroll down", "scroll down"),
                Task("scroll up a bit", "scroll up"), Task("go back", "click Back", "press cmd+["),
                Task("open the settings", "click Settings", "press cmd+,"),
                Task("print this", "click Print", "press cmd+p"),
                Task("click on the search field", "click Search"),
                Task("what does Kim want from me", "more"), Task("which meetings do I have tomorrow", "more"),
                Task("write Robin that I will be ten minutes late", "more", "click New message"),
                Task("put all mails from the railway into a new folder", "more"),
                Task("click on the", "wait", "more"), Task("I told her that yesterday already", "wait", "more"),
                Task("click into the message field", "click Message"),
                Task("click on the subject line", "click Subject"),
                Task("tap the to field please", "click To"), Task("go to the search box", "click Search"),
                Task("type see you on Friday", "type see you on Friday into Message"),
                Task("type kitchen offer into the search field", "type kitchen offer into Search"),
                Task("type minutes into the subject", "type minutes into Subject"),
                Task("Type thank you very much.", "type thank you very much into Message"),
                Task("undo that", "press cmd+z"), Task("select all", "press cmd+a", "click Select all"),
                Task("double click the mail from Kim", "double Kim: Offer for the kitchen"),
                Task("right click on drafts", "right Drafts"), Task("click on bold", "click Bold"),
                Task("click the button next", "click Next"), Task("add a star", "click Add star"),
                Task("type hello and send it", "more"), Task("click archive and then reply", "more"),
                Task("don't click archive", "more", "wait"),
                Task("click on the subject, no, on search", "more", "click Search"),
                Task("type the date of tomorrow", "more"), Task("click into the password field", "more"),
                Task("search for the offer of the kitchen", "more"), Task("type an answer to Robin", "more"),
                Task("click reply when Kim writes back", "more", "wait"),
                Task("write hello Kim into the message", "more", "type hello Kim into Message"),
                Task("he said I should click archive", "wait", "more"),
            ]),
        Screen(
            language: "German",
            elements: elements(
                "Archivieren, Neu laden, Senden, Als gelesen markieren, Neue Nachricht, Antworten, Allen antworten, "
                    + "Weiterleiten, Drucken, In den Papierkorb, Später erinnern, Markieren, Einstellungen, Hilfe, Zurück, "
                    + "Nächste, Vorherige, Datei anhängen, Fett, Kursiv, Link einfügen, Entwurf verwerfen, Filter, "
                    + "Nach Datum sortieren, Alles auswählen",
                "Suchen, An, Betreff, Nachricht",
                "Eingang, Entwürfe, Gesendet, Spam, Papierkorb, Alle Mails, Robin: Protokoll vom Dienstag, "
                    + "Kim: Angebot für die Küche, Bahn: Ihre Reise nach Hamburg, Sascha: Bilder vom Wochenende"),
            field: "Nachricht",
            tasks: [
                Task("klick auf Archivieren", "click Archivieren"),
                Task("lade die Seite neu", "click Neu laden", "press cmd+r"),
                Task("klick auf Antworten", "click Antworten"), Task("drück auf Weiterleiten", "click Weiterleiten"),
                Task("markier das als gelesen", "click Als gelesen markieren"),
                Task("erinner mich später daran", "click Später erinnern"),
                Task("geh zu den Entwürfen", "click Entwürfe"),
                Task("zeig mir die gesendeten Mails", "click Gesendet"),
                Task("öffne die Mail von Robin", "click Robin: Protokoll vom Dienstag"),
                Task("öffne die Bilder vom Wochenende", "click Sascha: Bilder vom Wochenende"),
                Task("öffne Safari", "open Safari"), Task("öffne den Kalender", "open Calendar"),
                Task("wechsel zu Slack", "open Slack"),
                Task("starte bitte Spotify", "open Spotify"), Task("scroll nach unten", "scroll down"),
                Task("scroll ein bisschen hoch", "scroll up"), Task("geh zurück", "click Zurück", "press cmd+["),
                Task("öffne die Einstellungen", "click Einstellungen", "press cmd+,"),
                Task("druck das aus", "click Drucken", "press cmd+p"), Task("klick auf das Suchfeld", "click Suchen"),
                Task("was will Kim von mir", "more"), Task("welche Termine habe ich morgen", "more"),
                Task("schreib Robin, dass ich zehn Minuten später komme", "more", "click Neue Nachricht"),
                Task("leg alle Mails von der Bahn in einen neuen Ordner", "more"),
                Task("klick auf den", "wait", "more"), Task("das habe ich ihr gestern schon gesagt", "wait", "more"),
                Task("klick in das Nachrichtenfeld", "click Nachricht"), Task("klick auf den Betreff", "click Betreff"),
                Task("tipp bitte auf das Feld An", "click An"), Task("geh ins Suchfeld", "click Suchen"),
                Task("tippe bis Freitag dann", "more", "type bis Freitag dann into Nachricht"),
                Task("tippe Angebot Küche ins Suchfeld", "type Angebot Küche into Suchen"),
                Task("gib Protokoll in den Betreff ein", "type Protokoll into Betreff"),
                Task("Tippe vielen lieben Dank.", "type vielen lieben Dank into Nachricht"),
                Task("mach das rückgängig", "press cmd+z"),
                Task("markiere alles", "press cmd+a", "click Alles auswählen"),
                Task("Doppelklick auf die Mail von Kim", "double Kim: Angebot für die Küche"),
                Task("Rechtsklick auf Entwürfe", "right Entwürfe"), Task("klick auf Fett", "click Fett"),
                Task("drück den Knopf Nächste", "click Nächste"), Task("häng eine Datei an", "click Datei anhängen"),
                Task("tippe Hallo und schick es ab", "more"),
                Task("klick auf Archivieren und dann auf Antworten", "more"),
                Task("klick nicht auf Archivieren", "more", "wait"),
                Task("klick auf Betreff, nein, auf Suchen", "more", "click Suchen"),
                Task("tippe das Datum von morgen", "more"), Task("klick in das Passwortfeld", "more"),
                Task("such nach dem Angebot für die Küche", "more"), Task("tippe eine Antwort an Robin", "more"),
                Task("klick auf Antworten, wenn Kim zurückschreibt", "more", "wait"),
                Task("schreib Hallo Kim in die Nachricht", "more", "type Hallo Kim into Nachricht"),
                Task("er meinte, ich soll auf Archivieren klicken", "wait", "more"),
            ]),
        // Written after the rules, to see how they do with something new.
        Screen(
            language: "English, second screen", app: "com.apple.Safari",
            elements: elements(
                "Close tab, New tab, Share, Downloads, Sign in, Cart, Menu, Compare, Add to wish list, Buy now, "
                    + "Show reviews, Previous picture, Next picture, Delivery options, Cookie settings, Accept all",
                "Address, Search products, Quantity, Postcode, Comment",
                "Kitchen, Garden, Lighting, Oak table, Folding chair, Reading lamp"),
            field: "Comment",
            tasks: [
                Task("click into the postcode", "click Postcode"),
                Task("click on the quantity field", "click Quantity"),
                Task("click into the address", "click Address"), Task("press on the comment box", "click Comment"),
                Task("type 10115 into the postcode field", "type 10115 into Postcode"),
                Task("type reading lamp in the search products field", "type reading lamp into Search products"),
                Task("type looks very sturdy", "type looks very sturdy into Comment"),
                Task("enter two into quantity", "more", "type two into Quantity"),
                Task("open a new tab", "press cmd+t", "click New tab"), Task("reload this page", "press cmd+r"),
                Task("undo", "press cmd+z"), Task("select everything", "press cmd+a"),
                Task("right click on the oak table", "right Oak table"), Task("show the reviews", "click Show reviews"),
                Task("go to lighting", "click Lighting"), Task("compare", "click Compare"),
                Task("scroll further down", "scroll down"), Task("open the folding chair", "click Folding chair"),
                Task("type nice table and post it", "more"), Task("how much is the oak table", "more"),
                Task("buy the lamp", "more", "click Buy now"),
                Task("not the garden, the kitchen", "more", "click Kitchen"),
                Task("type something friendly", "more"), Task("put two chairs into the cart", "more"),
                Task("click the third picture", "more"), Task("she typed her address into the field", "wait", "more"),
            ]),
        Screen(
            language: "German, second screen", app: "com.apple.Safari",
            elements: elements(
                "Tab schließen, Neuer Tab, Teilen, Downloads, Anmelden, Warenkorb, Menü, Vergleichen, Merken, "
                    + "Jetzt kaufen, Bewertungen anzeigen, Vorheriges Bild, Nächstes Bild, Lieferung, "
                    + "Cookie-Einstellungen, Alle akzeptieren",
                "Adresse, Produkte suchen, Menge, Postleitzahl, Kommentar",
                "Küche, Garten, Beleuchtung, Eichentisch, Klappstuhl, Leselampe"),
            field: "Kommentar",
            tasks: [
                Task("klick in die Postleitzahl", "click Postleitzahl"),
                Task("klick auf das Feld Menge", "click Menge"),
                Task("klick in die Adresse", "click Adresse"), Task("geh in das Kommentarfeld", "click Kommentar"),
                Task("tippe 10115 in das Feld Postleitzahl", "type 10115 into Postleitzahl"),
                Task("gib Leselampe in Produkte suchen ein", "type Leselampe into Produkte suchen"),
                Task("tippe wirkt sehr stabil", "type wirkt sehr stabil into Kommentar"),
                Task("gib zwei bei Menge ein", "more", "type zwei into Menge"),
                Task("öffne einen neuen Tab", "press cmd+t", "click Neuer Tab"),
                Task("lade die Seite neu", "press cmd+r"), Task("mach das wieder rückgängig", "press cmd+z"),
                Task("markier alles", "press cmd+a"), Task("Rechtsklick auf den Eichentisch", "right Eichentisch"),
                Task("zeig die Bewertungen", "click Bewertungen anzeigen"),
                Task("geh zu Beleuchtung", "click Beleuchtung"),
                Task("vergleichen", "click Vergleichen"), Task("scroll weiter runter", "scroll down"),
                Task("öffne den Klappstuhl", "click Klappstuhl"), Task("tippe schöner Tisch und schick es ab", "more"),
                Task("was kostet der Eichentisch", "more"), Task("kauf die Lampe", "more", "click Jetzt kaufen"),
                Task("nicht den Garten, die Küche", "more", "click Küche"), Task("tippe etwas Nettes", "more"),
                Task("leg zwei Stühle in den Warenkorb", "more"), Task("klick auf das dritte Bild", "more"),
                Task("sie hat ihre Adresse in das Feld getippt", "wait", "more"),
            ]),
    ]

    private struct Result {
        let time: Double
        let grade: String
        let answer: String
        let isLocal: Bool
    }

    /// The model in the folder that GALLIUM_LOCAL_MODEL names. What is missing there is downloaded.
    static func ready() async throws -> LiveLocalModel {
        guard let folder = ProcessInfo.processInfo.environment["GALLIUM_LOCAL_MODEL"] else {
            throw Problem.unexpected(detail: "GALLIUM_LOCAL_MODEL is missing")
        }
        let local = LiveLocalModel(folder: URL(filePath: folder))
        await local.setOn(true)
        for await state in await local.states() {
            if case .failed(let problem) = state { throw problem }
            if state == .ready { break }
        }
        return local
    }

    static func compare(key: String, repeats: Int, only: String?) async throws {
        let local = try await ready()
        let steps = Mutex<[Double]>([])
        func decider(_ local: LiveLocalModel?) -> JevDecisionModel {
            JevDecisionModel(
                key: { key }, apps: { apps.map { InstalledApp(bundleIdentifier: "app." + $0, name: $0) } },
                local: local,
                report: { timing in
                    if timing.step == .local { steps.withLock { $0.append(timing.duration / .milliseconds(1)) } }
                })
        }
        let (before, now) = (decider(nil), decider(local))
        var cost = Decimal()
        for screen in screens where only.map(screen.language.contains) ?? true {
            let view = ScreenView(
                frontApp: screen.app, windowTitle: "Start", elements: screen.elements,
                cursor: screen.elements.first { $0.label == screen.field }?.id)
            var start = ContinuousClock.now
            await now.prepare(for: view)
            print("\(screen.language): loaded and read in \(milliseconds(since: start)) ms")
            start = .now
            steps.withLock { $0 = [] }
            var results: [String: [Result]] = [:]
            for round in 0..<repeats {
                for task in screen.tasks {
                    var line = "  \(task.text)"
                    for (name, decider) in [("without", before), ("with", now)] {
                        let start = ContinuousClock.now
                        let decision = try await decider.decide(
                            DecisionRequest(task.text, origin: .speech, screen: view))
                        let answer = answer(decision, on: screen)
                        let result = Result(
                            time: milliseconds(since: start), grade: grade(answer, task), answer: answer,
                            isLocal: decision.source == .localModel)
                        results[name, default: []].append(result)
                        cost += decision.usage?.costInUSD ?? 0
                        line +=
                            " | \(name) \(result.grade) \(Int(result.time)) ms: \(answer)"
                            + (result.isLocal ? " (local)" : "")
                    }
                    if round == 0 || line.contains("WRONG") { print(line) }
                }
            }
            for name in ["without", "with"] {
                let all = results[name] ?? []
                print(
                    "\(screen.language) \(name) local model, \(all.count): right \(all.count { $0.grade == "right" }), "
                        + "passed on \(all.count { $0.grade == "passed on" }), wrong \(all.count { $0.grade == "WRONG" }), "
                        + "to the main model \(all.count { $0.answer == "more" }), \(spread(all.map(\.time)))")
            }
            let done = (results["with"] ?? []).filter(\.isLocal)
            print(
                "\(screen.language) steps of the local model: \(done.count), wrong "
                    + "\(done.count { $0.grade == "WRONG" }), decided in \(spread(done.map(\.time))), "
                    + "its own answer in \(spread(steps.withLock { $0 }))")
        }
        // The question about a step has no cost of its own in a decision.
        print("Cost of the judgements: $\(cost)")
        await local.stop()
    }

    /// Passing a request on costs time. Doing something else is a mistake.
    private static func grade(_ answer: String, _ task: Task) -> String {
        task.right.contains(answer) ? "right" : ["more", "wait"].contains(answer) ? "passed on" : "WRONG"
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        ((.now - start) / .milliseconds(1)).rounded()
    }

    private static func spread(_ times: [Double]) -> String {
        let times = times.sorted()
        guard !times.isEmpty else { return "never" }
        return "median \(Int(times[times.count / 2])) ms, p95 \(Int(times[times.count * 95 / 100])) ms"
    }

    private static func answer(_ decision: Decision, on screen: Screen) -> String {
        func label(_ id: String) -> String { screen.elements.first { $0.id == id }?.label ?? "?" }
        func name(_ call: ToolCall) -> String {
            switch call {
            case .click(.element(let id), let kind): "\(kind == .single ? "click" : kind.rawValue) \(label(id))"
            case .type(let text, into: .element(let id)?): "type \(text) into \(label(id))"
            case .openApp(let id): "open \(id.split(separator: ".").last ?? "?")"
            case .scroll(let direction, _): "scroll \(direction.rawValue)"
            case .press(let keys): "press \(keys)"
            default: "\(call)"
            }
        }
        return switch decision.route {
        case .act(let call), .askFirst(let call?): name(call)
        case .ignore: "wait"
        case .chat, .mainModel, .askFirst(nil): "more"
        }
    }
}
