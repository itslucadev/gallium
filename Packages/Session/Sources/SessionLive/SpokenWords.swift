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

    /// Lower case words without punctuation and accents.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }

    private static func set(_ phrases: String...) -> Set<String> { Set(phrases.map(normalized)) }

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
        "stop", "stop it", "stop that", "please stop", "cancel", "cancel that", "halt",
        "stopp", "stopp das", "hör auf", "aufhören", "abbrechen", "brich ab", "brich das ab")
}
