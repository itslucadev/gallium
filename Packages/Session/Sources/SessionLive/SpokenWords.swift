import Core
import Foundation

/// Fixed words that work without any model. Only whole sentences count, never a part of one.
enum SpokenWords {
    enum Consent { case yes, no, unclear }

    static func consent(_ text: String, to kind: Confirmation.Kind) -> Consent {
        let words = normalized(text)
        if yes.contains(words) || yesTo[kind, default: []].contains(words) { return .yes }
        return no.contains(words) || stop.contains(words) ? .no : .unclear
    }

    static func isStop(_ text: String) -> Bool { stop.contains(normalized(text)) }

    /// Whether this only asks to continue what came right before.
    static func isGoOn(_ text: String) -> Bool { goOn.contains(normalized(text)) }

    /// Whether Gallium itself just said these words.
    static func isEcho(_ text: String, of spoken: String) -> Bool {
        let words = normalized(text)
        return !words.isEmpty && " \(normalized(spoken)) ".contains(" \(words) ")
    }

    /// Whether this only asks to do again what came right before.
    static func isRepeat(_ text: String) -> Bool { again.contains(normalized(text)) }

    /// Whether at least half of the words are what Gallium just said, in the same order: its echo, badly understood.
    static func isNearlyEcho(_ text: String, of spoken: String) -> Bool {
        let words = normalized(text).split(separator: " ")
        // The length of the longest common sequence with the words so far.
        var common = [Int](repeating: 0, count: words.count + 1)
        for said in normalized(spoken).split(separator: " ") {
            var diagonal = 0
            for index in words.indices {
                let above = common[index + 1]
                common[index + 1] = words[index] == said ? diagonal + 1 : max(above, common[index])
                diagonal = above
            }
        }
        return !words.isEmpty && common[words.count] * 2 >= words.count
    }

    /// Whether this is only one of the fixed words, which mean nothing without what came before.
    static func isFixed(_ text: String) -> Bool {
        let words = normalized(text)
        return ([yes, no, goOn, again, stop] + yesTo.values).contains { $0.contains(words) }
    }

    /// Whether the first or last word is Gallium's name, as when calling someone.
    static func callsGallium(_ text: String) -> Bool {
        let words = normalized(text).split(separator: " ").map(String.init)
        guard let first = words.first(where: { !greetings.contains($0) }), let last = words.last else { return false }
        return isName(first) || isName(last)
    }

    /// Whether both say nearly the same, as when someone was not heard. One word is not enough: people say "right" all
    /// the time.
    static func isNearlySame(_ text: String, _ other: String) -> Bool {
        let words = Set(normalized(text).split(separator: " "))
        let others = Set(normalized(other).split(separator: " "))
        guard min(words.count, others.count) >= 2 else { return false }
        return words.intersection(others).count * 4 >= words.union(others).count * 3
    }

    /// One wrong letter is allowed, since recognition does not know the name.
    private static func isName(_ word: String) -> Bool {
        let name = Array("gallium")
        let word = Array(word)
        guard abs(word.count - name.count) <= 1 else { return false }
        let start = zip(word, name).prefix { $0 == $1 }.count
        let end = zip(word.reversed(), name.reversed()).prefix { $0 == $1 }.count
        return start + end >= max(word.count, name.count) - 1
    }

    /// Whether both are the same words.
    static func isSame(_ text: String, _ other: String) -> Bool { normalized(text) == normalized(other) }

    /// Changes nothing about what was asked for.
    static func isPolite(_ word: String) -> Bool { polite.contains(normalized(word)) }

    /// Lower case words without punctuation and accents.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }

    private static func set(_ phrases: String...) -> Set<String> { Set(phrases.map(normalized)) }

    private static let polite = set("", "please", "thanks", "bitte", "danke", "mal")
    private static let greetings = set("hey", "hi", "hallo", "hello", "ok", "okay", "du", "so")
    private static let yes = set(
        "yes", "yes please", "yeah", "yep", "yes do it", "do it", "yes go ahead", "go ahead", "yes confirm", "confirm",
        "ja", "ja bitte", "ja gerne", "ja mach das", "ja mach es", "mach das", "mach es", "ja bestätigen", "bestätigen")
    private static let yesTo: [Confirmation.Kind: Set<String>] = [
        .send: set("send it", "yes send it", "ja senden", "ja abschicken", "ja schick es ab"),
        .delete: set("delete it", "yes delete it", "ja löschen", "ja lösch es"),
        .buy: set("buy it", "yes buy it", "ja kaufen", "ja kauf es"),
        .pay: set("pay it", "yes pay it", "ja bezahlen", "ja bezahl es"),
        .close: set("close it", "yes close it", "ja schließen", "ja schließ es"),
    ]
    private static let no = set(
        "no", "nope", "no thanks", "no thank you", "don't", "no don't", "don't do it", "never mind",
        "nein", "nee", "nein danke", "lieber nicht", "nein lieber nicht", "nicht", "mach das nicht",
        "nein mach das nicht")
    private static let goOn = set(
        "go on", "please go on", "continue", "please continue", "carry on", "keep going", "resume",
        "weiter", "weitermachen", "mach weiter", "bitte mach weiter", "mach bitte weiter", "fortfahren", "fahr fort")
    private static let again = set(
        "again", "once more", "try again", "please try again", "try it again", "try that again", "do it again", "retry",
        "noch mal", "nochmal", "noch einmal", "bitte noch mal", "bitte nochmal", "bitte noch einmal",
        "versuch es noch mal", "versuch es nochmal", "versuch es noch einmal", "probier es noch mal",
        "probier es nochmal", "probier es noch einmal", "mach es noch mal", "mach es nochmal", "mach es noch einmal")
    private static let stop = set(
        "stop", "stop it", "stop that", "stop now", "please stop", "stop please", "cancel", "cancel that", "halt",
        "stopp", "stopp das", "stopp jetzt", "stopp bitte", "bitte stopp", "stop bitte", "bitte stop", "hör auf",
        "hör bitte auf", "hör auf bitte", "bitte hör auf", "aufhören", "bitte aufhören", "abbrechen", "bitte abbrechen",
        "brich ab", "brich bitte ab", "brich das ab")
}
