import Foundation
import NaturalLanguage

/// Parakeet writes 25 languages but does not say which one it heard, so the text has to tell.
enum SpokenLanguage {
    /// Nil if the text is too short to be sure.
    static func of(_ text: String, preferred: [String] = Locale.preferredLanguages) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = supported
        // What the user has set on the Mac is far more likely than a similar language.
        let own = Set(preferred.compactMap { Locale.Language(identifier: $0).languageCode?.identifier })
        recognizer.languageHints = Dictionary(
            supported.map { ($0, own.contains($0.rawValue) ? 1 : 0.05) }, uniquingKeysWith: max)
        recognizer.processString(text)
        guard let (language, probability) = recognizer.languageHypotheses(withMaximum: 1).first, probability >= 0.6
        else { return nil }
        return Locale.Language(identifier: language.rawValue)
    }

    private static let supported: [NLLanguage] = [
        .bulgarian, .croatian, .czech, .danish, .dutch, .english, .finnish, .french, .german, .greek, .hungarian,
        .italian, .polish, .portuguese, .romanian, .russian, .slovak, .spanish, .swedish, .ukrainian,
    ]
}
