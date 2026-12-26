import Core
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
    private static let visit = [("go to ", ""), ("geh auf ", ""), ("gehe auf ", ""), ("geh zu ", ""), ("ruf ", " auf")]
    private static let click = [
        ("click on ", ""), ("click ", ""), ("press ", ""), ("klicke auf ", ""), ("klick auf ", ""),
        ("drücke auf ", ""), ("drück auf ", ""),
    ]
    private static let quit = [
        ("close ", ""), ("quit ", ""), ("schließ ", ""), ("schließe ", ""), ("schliess ", ""), ("schliesse ", ""),
        ("beende ", ""), ("mach ", " zu"), ("can you close ", ""), ("can you quit ", ""), ("kannst du ", " schließen"),
        ("kannst du ", " beenden"), ("kannst du ", " zumachen"),
    ]
    private static let beginnings: Set = [
        "please", "bitte", "okay", "ok", "so", "also", "und", "and", "then", "dann", "jetzt", "now", "ähm", "äh", "um",
        "uh",
    ]
    // Longer ones first.
    private static let articles = [
        "the website ", "die webseite ", "die website ", "die seite ", "the ", "den ", "die ", "das ",
    ]

    func call(for text: String, on screen: ScreenView?, apps: [InstalledApp]) -> ToolCall? {
        let sentence = plain(text)
        if Self.scrollDown.contains(sentence) { return .scroll(.down, at: nil) }
        if Self.scrollUp.contains(sentence) { return .scroll(.up, at: nil) }
        if let names = names(in: sentence, after: Self.open) {
            // Somebody who has an app of this name means the app.
            return app(names, in: apps).map { .openApp($0.bundleIdentifier) } ?? website(names)
        }
        if let names = names(in: sentence, after: Self.visit), let site = website(names) { return site }
        if let names = names(in: sentence, after: Self.quit) {
            return app(names, in: apps).map { .quitApp($0.bundleIdentifier) }
        }
        if let names = names(in: sentence, after: Self.click) {
            let matches = (screen?.controls ?? []).filter { names.contains(plain($0.label)) }
            return matches.count == 1 ? .click(.element(matches[0].id), .single) : nil
        }
        return nil
    }

    private func website(_ names: Set<String>) -> ToolCall? {
        names.compactMap(Websites.address).first.map { .openURL($0) }
    }

    private func app(_ names: Set<String>, in apps: [InstalledApp]) -> InstalledApp? {
        let matches = apps.filter { app in app.names.contains { names.contains($0.lowercased()) } }
        return matches.count == 1 ? matches[0] : nil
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
