import Foundation

/// What typed text means while Gallium asks for a yes. Any program can fill in a text field, so a yes never counts.
enum TypedAnswer: Equatable {
    case yes, no, stop
    /// Anything else, an unknown way to say yes included: a no, and a new instruction.
    case correction

    init(_ text: String) {
        let words = Self.normalized(text)
        self =
            Self.yesWords.contains(words)
            ? .yes : Self.noWords.contains(words) ? .no : Self.stopWords.contains(words) ? .stop : .correction
    }

    /// Lower case words without punctuation and accents.
    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func set(_ phrases: String...) -> Set<String> { Set(phrases.map(normalized)) }

    private static let yesWords = set(
        "yes", "y", "yes please", "yeah", "yep", "ok", "okay", "sure", "do it", "yes do it", "go ahead", "yes go ahead",
        "confirm", "yes confirm", "agree", "send it", "yes send it", "delete it", "yes delete it", "buy it",
        "yes buy it", "pay it", "yes pay it", "close it", "yes close it",
        "ja", "j", "jo", "ja bitte", "ja gerne", "klar", "mach das", "ja mach das", "mach es", "ja mach es",
        "bestätigen", "ja bestätigen", "ja senden", "ja abschicken", "ja schick es ab", "ja löschen", "ja lösch es",
        "ja kaufen", "ja kauf es", "ja bezahlen", "ja bezahl es", "ja schließen", "ja schließ es")
    private static let noWords = set(
        "no", "n", "nope", "no thanks", "no thank you", "don't", "no don't", "don't do it", "never mind",
        "nein", "nee", "nein danke", "lieber nicht", "nein lieber nicht", "nicht", "mach das nicht",
        "nein mach das nicht")
    private static let stopWords = set(
        "stop", "stop it", "stop that", "stop now", "please stop", "stop please", "cancel", "cancel that", "halt",
        "stopp", "stopp das", "stopp jetzt", "stopp bitte", "bitte stopp", "stop bitte", "bitte stop", "hör auf",
        "hör bitte auf", "hör auf bitte", "bitte hör auf", "aufhören", "bitte aufhören", "abbrechen", "bitte abbrechen",
        "brich ab", "brich bitte ab", "brich das ab")
}
