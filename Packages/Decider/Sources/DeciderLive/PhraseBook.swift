import Core
import Decider
import Foundation

/// Understands a few whole sentences in English and German without any model. It acts only if the name fits exactly
/// one app or control; everything else is not its business.
struct PhraseBook: Sendable {
    private static let scrollDown: Set = [
        "scroll down", "scroll runter", "scrolle runter", "scroll nach unten", "scrolle nach unten",
        "nach unten scrollen", "runter scrollen",
    ]
    private static let scrollUp: Set = [
        "scroll up", "scroll hoch", "scrolle hoch", "scroll nach oben", "scrolle nach oben", "nach oben scrollen",
        "hoch scrollen",
    ]
    // Longer beginnings first: "click on" before "click".
    private static let open = [
        ("open ", ""), ("launch ", ""), ("öffne ", ""), ("starte ", ""), ("mach ", " auf"), ("can you open ", ""),
        ("kannst du ", " öffnen"), ("kannst du ", " aufmachen"),
    ]
    private static let visit = [
        ("go to ", ""), ("geh auf ", ""), ("gehe auf ", ""), ("geh zu ", ""),
        // As recognition often hears it.
        ("ge auf ", ""), ("ruf ", " auf"),
    ]
    private static let click = [
        ("click on ", ""), ("click ", ""), ("press ", ""), ("klicke auf ", ""), ("klick auf ", ""),
        ("drücke auf ", ""), ("drück auf ", ""), ("klick in ", ""), ("klicke in ", ""), ("geh in ", ""),
        ("click into ", ""), ("click in ", ""), ("tipp auf ", ""), ("tippe auf ", ""),
    ]
    private static let quit = [
        ("close ", ""), ("quit ", ""), ("schließ ", ""), ("schließe ", ""), ("schliess ", ""), ("schliesse ", ""),
        ("beende ", ""), ("mach ", " zu"), ("can you close ", ""), ("can you quit ", ""), ("kannst du ", " schließen"),
        ("kannst du ", " beenden"), ("kannst du ", " zumachen"),
    ]
    private static let textFields: Set = [
        "text field", "textfield", "text box", "textbox", "input", "input field", "field", "textfeld", "eingabefeld",
        "feld", "text-feld",
    ]
    private static let searchFields: Set = [
        "search field", "search bar", "search box", "search", "suchfeld", "suchleiste", "suchzeile", "suche",
    ]
    private static let beginnings: Set = [
        "please", "bitte", "okay", "ok", "so", "also", "und", "and", "then", "dann", "jetzt", "now", "ähm", "äh", "um",
        "uh",
    ]
    private static let connectors: Set = ["und", "and", "dann", "then"]
    // Longer ones first.
    private static let articles = [
        "the website ", "die webseite ", "die website ", "die seite ", "the ", "den ", "die ", "das ",
    ]

    func call(for text: String, on screen: ScreenView?, apps: [InstalledApp]) -> ToolCall? {
        let sentence = plain(text)
        if Self.scrollDown.contains(sentence) { return .scroll(.down, at: nil) }
        if Self.scrollUp.contains(sentence) { return .scroll(.up, at: nil) }
        if let key = SpokenShortcuts.call(for: sentence, on: screen) { return key }
        if let search = SpokenSearch.call(for: sentence) { return search }
        if let names = names(in: sentence, after: Self.open) {
            // Somebody who has an app of this name means the app.
            return (app(names, in: apps) ?? defaultApp(names, in: apps)).map { .openApp($0.bundleIdentifier) }
                ?? website(names)
        }
        if let names = names(in: sentence, after: Self.visit), let site = website(names) { return site }
        if let names = names(in: sentence, after: Self.quit) {
            return app(names, in: apps).map { .quitApp($0.bundleIdentifier) }
        }
        if let names = names(in: sentence, after: Self.click) {
            let matches = (screen?.controls ?? []).filter { names.contains(plain($0.label)) }
            let target = matches.count == 1 ? matches[0] : matches.isEmpty ? field(names, on: screen) : nil
            return target.map { .click(.element($0.id), .single) }
        }
        return nil
    }

    /// "Google" in it is a place or a verb, or somebody else who is spoken to. The model has to tell.
    func isSearch(_ text: String) -> Bool { SpokenSearch.call(for: plain(text)) != nil }

    /// "The text field", "das Suchfeld": the only one there is, whatever it is called.
    private func field(_ names: Set<String>, on screen: ScreenView?) -> ScreenElement? {
        let entries = (screen?.elements ?? []).filter {
            !$0.isSecure && ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains($0.role)
        }
        let isSearch = !names.isDisjoint(with: Self.searchFields)
        guard isSearch || !names.isDisjoint(with: Self.textFields) else { return nil }
        if entries.count == 1 { return entries[0] }
        let searches = entries.filter { entry in
            entry.role == "AXSearchField" || ["search", "such"].contains { entry.label.lowercased().contains($0) }
        }
        return isSearch && searches.count == 1 ? searches[0] : nil
    }

    /// The harmless step that the text begins with, if it is said completely.
    func firstStep(of text: String, apps: [InstalledApp]) -> FirstStep? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        // "Öffne, Safari": a comma may also be a breath, so the first few parts count together as well.
        let ends = words.indices.dropFirst().filter { isBreak(words[$0 - 1], before: words[$0]) } + [words.count]
        for end in ends.prefix(3) {
            let part = words[..<end].map { $0.trimmingCharacters(in: .punctuationCharacters.subtracting(["."])) }
                .joined(separator: " ")
            guard let call = call(for: part, on: nil, apps: apps) else { continue }
            // The words of a search may go on: "hotels" and then "in Hamburg".
            guard call.isEasyToUndo, SpokenSearch.call(for: plain(part)) == nil else { return nil }
            let mayGoOn = end == words.count && hasLongerName(plain(part), apps: apps)
            return FirstStep(
                call, text: part, words: end, end: end < words.count ? .certain : mayGoOn ? .open : .likely)
        }
        return nil
    }

    private func isBreak(_ word: String, before next: String) -> Bool {
        let isNew = Self.connectors.contains(next.lowercased().trimmingCharacters(in: .punctuationCharacters))
        return isNew || word.last.map { ",.;!?".contains($0) } == true
    }

    /// Whether an app or website could still be meant whose name begins with what this names.
    private func hasLongerName(_ sentence: String, apps: [InstalledApp]) -> Bool {
        let frames = (Self.open + Self.visit).filter { $0.1.isEmpty }
        guard let names = names(in: sentence, after: frames) else { return false }
        let known = apps.flatMap(\.names).map { $0.lowercased() } + Websites.names
        return names.contains { name in known.contains { $0.hasPrefix(name + " ") } }
    }

    private func website(_ names: Set<String>) -> ToolCall? {
        names.compactMap(Websites.address).first.map { .openURL($0) }
    }

    private func app(_ names: Set<String>, in apps: [InstalledApp]) -> InstalledApp? {
        let matches = apps.filter { app in app.names.contains { names.contains($0.lowercased()) } }
        return matches.count == 1 ? matches[0] : nil
    }

    /// "The browser" is the one the user has chosen in macOS. Only for opening: what to close is the one they look at.
    private func defaultApp(_ names: Set<String>, in apps: [InstalledApp]) -> InstalledApp? {
        guard let kind = names.lazy.compactMap(AppKind.init(named:)).first else { return nil }
        return apps.first { $0.kinds.contains(kind) }
    }

    /// Lower case, without the punctuation around it, "please" and what people say before they get to the point.
    private func plain(_ text: String) -> String {
        let edges = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        var words = text.lowercased().trimmingCharacters(in: edges).split(whereSeparator: \.isWhitespace)
        while words.count > 1, Self.beginnings.contains(words[0].trimmingCharacters(in: edges)) { words.removeFirst() }
        if let last = words.last, ["please", "bitte"].contains(last) { words.removeLast() }
        // "Öffne bitte mal Google": right after the verb they name nothing.
        while words.count > 2, ["bitte", "mal"].contains(words[1]) { words.remove(at: 1) }
        return words.joined(separator: " ").trimmingCharacters(in: edges)
    }

    /// What the sentence names, with and without its article. Nil if it begins or ends differently.
    private func names(in sentence: String, after frames: [(start: String, end: String)]) -> Set<String>? {
        guard let frame = frames.first(where: { sentence.hasPrefix($0.start) && sentence.hasSuffix($0.end) }),
            sentence.count > frame.start.count + frame.end.count
        else { return nil }
        let name = String(sentence.dropFirst(frame.start.count).dropLast(frame.end.count))
        guard let article = Self.articles.first(where: name.hasPrefix) else { return [name] }
        return [name, String(name.dropFirst(article.count))]
    }
}

extension ToolCall {
    /// Nothing gets lost by it and nobody else learns of it.
    fileprivate var isEasyToUndo: Bool {
        switch self {
        case .openApp, .openURL, .scroll: true
        default: false
        }
    }
}
