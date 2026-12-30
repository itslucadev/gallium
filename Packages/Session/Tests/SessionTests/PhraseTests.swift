import Core
import Foundation
import Testing

@testable import SessionLive

@Suite struct PhraseTests {
    @Test func everyStringIsTranslated() throws {
        struct Catalog: Decodable {
            struct Entry: Decodable { let localizations: [String: Localization] }
            struct Localization: Decodable { let stringUnit: Unit }
            struct Unit: Decodable { let state, value: String }
            let strings: [String: Entry]
        }
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/SessionLive/Resources/Localizable.xcstrings").standardized
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        #expect(!catalog.strings.isEmpty)
        for (key, entry) in catalog.strings {
            for (code, language) in [("en", english), ("de", german)] {
                let unit = try #require(entry.localizations[code]?.stringUnit, "\(key) in \(code)")
                #expect(unit.state == "translated")
                // The language of the request counts, whatever the language of the Mac.
                #expect(
                    Phrases().text(key, in: language, "X") == unit.value.replacingOccurrences(of: "%@", with: "X"))
            }
        }
    }

    @Test func shortRequestsAreTakenForTheLanguageOfTheConversation() {
        #expect(Phrases.language(of: "Safari", otherwise: german) == german)
        #expect(Phrases.language(of: "Safari", otherwise: english) == english)
        #expect(Phrases.language(of: "Schreib eine Notiz mit dem Wort Hallo", otherwise: english) == german)
        #expect(Phrases.language(of: "Write a note with the word hello", otherwise: german) == english)
    }

    @Test func theQuestionNamesTheTarget() {
        for kind in Confirmation.Kind.allCases {
            let question = Phrases().question(for: Confirmation(kind: kind, target: "100% %@"), in: german)
            #expect(question.contains("„100% %@“"))
        }
    }
}
