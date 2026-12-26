import Core
import Decider
import DeciderLive
import Foundation

/// Compares a small local model that knows only single steps with the decision model: the same screens, the same
/// requests, German and English apart. The local model has to be served at 127.0.0.1:8091 by llama.cpp.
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
        let elements: [ScreenElement]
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
                    + "Railway: Your trip to Hamburg, Sascha: Pictures of the weekend"),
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
            ]),
    ]

    let decider: JevDecisionModel
    private let session = URLSession(configuration: .ephemeral)

    static func compare(key: String, repeats: Int) async throws {
        let decider = JevDecisionModel(
            key: { key }, apps: { apps.map { InstalledApp(bundleIdentifier: "app." + $0, name: $0) } }, report: { _ in }
        )
        let own = SmallModel(decider: decider)
        for screen in screens {
            // The list is read when the screen changes, before anybody speaks.
            let start = ContinuousClock.now
            _ = try await own.complete(screen, "")
            print(
                "\(screen.language): list of \(screen.elements.count + apps.count) read in \(milliseconds(since: start)) ms"
            )
            var local: [(Double, String)] = []
            var cloud: [(Double, String)] = []
            for round in 0..<repeats {
                for task in screen.tasks {
                    let (time, answer) = try await own.askLocal(screen, task.text)
                    let (cloudTime, cloudAnswer) = await own.askDecider(screen, task.text)
                    local.append((time, grade(answer, task)))
                    cloud.append((cloudTime, grade(cloudAnswer, task)))
                    if round == 0 {
                        print(
                            "  \(task.text) | local \(grade(answer, task)) \(Int(time)) ms: \(answer) | "
                                + "today \(grade(cloudAnswer, task)) \(Int(cloudTime)) ms: \(cloudAnswer)")
                    }
                }
            }
            for (name, all) in [("local", local), ("today", cloud)] {
                let times = all.map(\.0).sorted()
                print(
                    "\(screen.language) \(name): right \(all.count { $0.1 == "right" }), passed on "
                        + "\(all.count { $0.1 == "passed on" }), wrong \(all.count { $0.1 == "WRONG" }) of \(all.count), "
                        + "median \(Int(times[times.count / 2])) ms, p95 \(Int(times[times.count * 95 / 100])) ms")
            }
        }
    }

    /// Passing a request on costs time. Doing something else is a mistake.
    private static func grade(_ answer: String, _ task: Task) -> String {
        task.right.contains(answer) ? "right" : ["more", "wait"].contains(answer) ? "passed on" : "WRONG"
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        ((.now - start) / .milliseconds(1)).rounded()
    }

    private func askDecider(_ screen: Screen, _ text: String) async -> (Double, String) {
        let start = ContinuousClock.now
        let view = ScreenView(frontApp: "app.Mail", windowTitle: "Mail", elements: screen.elements)
        let decision = try? await decider.decide(DecisionRequest(text, origin: .speech, screen: view))
        let time = Self.milliseconds(since: start)
        func name(_ call: ToolCall) -> String {
            switch call {
            case .click(.element(let id), _): "click \(screen.elements.first { $0.id == id }?.label ?? "?")"
            case .openApp(let id): "open \(id.split(separator: ".").last ?? "?")"
            case .scroll(let direction, _): "scroll \(direction.rawValue)"
            case .press(let keys): "press \(keys)"
            default: "\(call)"
            }
        }
        switch decision?.route {
        case .act(let call), .askFirst(let call?): return (time, name(call))
        case .ignore: return (time, "wait")
        default: return (time, "more")
        }
    }

    private func askLocal(_ screen: Screen, _ text: String) async throws -> (Double, String) {
        let start = ContinuousClock.now
        let answer = try await complete(screen, text)
        let time = Self.milliseconds(since: start)
        let lines = answer.split(separator: "\n").map(String.init)
        guard lines.count == 1, let first = lines.first else { return (time, lines.isEmpty ? "wait" : "more") }
        let words = first.split(separator: " ").map(String.init)
        let names = screen.elements.map { "click " + $0.label } + Self.apps.map { "open " + $0 }
        switch words.first {
        case "click" where words.count == 2, "double" where words.count == 2:
            guard let number = Int(words[1]), names.indices.contains(number - 1) else { return (time, "more") }
            return (time, names[number - 1])
        case "scroll": return (time, words.prefix(2).joined(separator: " "))
        case "key":
            let known = [
                "print": "press cmd+p", "reload": "press cmd+r", "back": "press cmd+[", "settings": "press cmd+,",
            ]
            return (time, known[words.dropFirst().joined(separator: " ")] ?? first)
        case "wait": return (time, "wait")
        case "look", "tell", "next", "write", "show": return (time, "more")
        default: return (time, first)
        }
    }

    private func complete(_ screen: Screen, _ text: String) async throws -> String {
        let kinds = ["AXButton": "button", "AXTextField": "field", "AXRow": "item"]
        let list =
            (screen.elements.map { "\(kinds[$0.role] ?? "button") \($0.label)" } + Self.apps.map { "app \($0)" })
            .enumerated().map { String(format: "%03d ", $0 + 1) + $1 }.joined(separator: "\n")
        // The format this model was trained with.
        let prompt =
            "<|im_start|>system\nYou control the computer. Answer only with actions.<|im_end|>\n<|im_start|>user\n"
            + "On screen:\n\(list)\n\nThe person said: \(text)"
            + (text.isEmpty ? "" : "<|im_end|>\n<|im_start|>assistant\n<think></think>\n")
        struct Body: Encodable {
            let prompt: String
            let length: Int
            let temperature = 0
            let isCached = true

            enum CodingKeys: String, CodingKey {
                case prompt, temperature
                case length = "n_predict"
                case isCached = "cache_prompt"
            }
        }
        struct Answer: Decodable { let content: String }
        guard let url = URL(string: "http://127.0.0.1:8091/completion") else { return "" }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(prompt: prompt, length: text.isEmpty ? 0 : 40))
        let (data, _) = try await session.data(for: request)
        return try JSONDecoder().decode(Answer.self, from: data).content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
