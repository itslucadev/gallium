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
    private static let open = [("open ", ""), ("launch ", ""), ("öffne ", ""), ("starte ", ""), ("mach ", " auf")]
    private static let click = [
        ("click on ", ""), ("click ", ""), ("press ", ""), ("klicke auf ", ""), ("klick auf ", ""),
        ("drücke auf ", ""), ("drück auf ", ""),
    ]
    private static let articles = ["the ", "den ", "die ", "das "]

    func call(for text: String, on screen: ScreenView?, apps: [InstalledApp]) -> ToolCall? {
        let sentence = plain(text)
        if Self.scrollDown.contains(sentence) { return .scroll(.down, at: nil) }
        if Self.scrollUp.contains(sentence) { return .scroll(.up, at: nil) }
        if let names = names(in: sentence, after: Self.open) {
            let matches = apps.filter { app in app.names.contains { names.contains($0.lowercased()) } }
            return matches.count == 1 ? .openApp(matches[0].bundleIdentifier) : nil
        }
        if let names = names(in: sentence, after: Self.click) {
            let matches = (screen?.controls ?? []).filter { names.contains(plain($0.label)) }
            return matches.count == 1 ? .click(.element(matches[0].id), .single) : nil
        }
        return nil
    }

    /// Lower case, without the punctuation around it and without "please".
    private func plain(_ text: String) -> String {
        let edges = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        var words = text.lowercased().trimmingCharacters(in: edges).split(whereSeparator: \.isWhitespace)
        if let first = words.first, ["please", "bitte", "please,", "bitte,"].contains(first) { words.removeFirst() }
        if let last = words.last, ["please", "bitte"].contains(last) { words.removeLast() }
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
