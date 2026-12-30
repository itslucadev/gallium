import Foundation
import Synchronization
import Testing

@testable import HearingLive

@Suite struct QwenRecognizerTests {
    /// A made up answer of the program: its text and how sure it is of every token.
    private func reply(_ text: String, _ sure: [Double]) -> Data {
        let tokens = sure.map { #"{"logprob":\#(log($0))}"# }.joined(separator: ",")
        return Data(#"{"content":"\#(text)","completion_probabilities":[\#(tokens)]}"#.utf8)
    }

    private func recognizer(
        _ answer: @escaping @Sendable (_ language: String?) -> Data
    ) -> QwenRecognizer {
        QwenRecognizer(languages: ["German", "English"]) { question in
            let given = question.prompt.text.firstMatch(of: /language (\w+)<asr_text>$/).map { String($0.1) }
            return answer(given)
        }
    }

    @Test func aSureGuessCounts() async throws {
        let subject = recognizer { _ in reply("language German<asr_text>Neuer Tab", [1, 0.95, 1, 0.9, 0.9]) }
        #expect(try await subject.recognition(of: silence(1), after: nil).text == "Neuer Tab")
    }

    @Test func anUnsureGuessIsComparedInTheLanguagesOfTheUser() async throws {
        let subject = recognizer { language in
            switch language {
            case nil: reply("language Russian<asr_text>\u{041d}\u{0435}\u{0442}", [1, 0.99, 1, 0.9])
            case "German": reply("Rückgängig", [0.8, 0.8])
            default: reply("Okay, yes.", [0.5, 0.9])
            }
        }
        #expect(try await subject.recognition(of: silence(1), after: nil).text == "Rückgängig")
        // Longer speech of a guest stays what it is.
        #expect(try await subject.recognition(of: silence(5), after: nil).text == "\u{041d}\u{0435}\u{0442}")
    }

    @Test func nobodySpoke() async throws {
        let subject = recognizer { language in
            language == nil ? reply("language None<asr_text>", [1, 1, 1]) : reply("Invented", [1])
        }
        #expect(try await subject.text(of: silence(1), speech: UUID()) == "")
    }

    /// Every piece fits into what the program can hold, and what was understood once is not asked for again.
    @Test func longSpeechIsHeardInPieces() async throws {
        let lengths = Mutex<[Int]>([])
        let subject = QwenRecognizer(languages: ["German", "English"]) { question in
            let bytes = Data(base64Encoded: question.prompt.media[0])!.count
            let count = lengths.withLock { all in
                all.append((bytes - 44) / 2)
                return all.count
            }
            return self.reply("language German<asr_text>Teil \(count)", [1, 1, 1])
        }
        let speech = UUID()
        // Pauses after 10 and after 21 s.
        let audio =
            tone(.user, 10) + silence(0.5) + tone(.user, 10.5) + silence(0.5) + tone(.user, 8)
        #expect(try await subject.text(of: audio, speech: speech) == "Teil 1 Teil 2 Teil 3")
        let first = lengths.withLock { $0 }
        #expect(first.reduce(0, +) == audio.count && first.allSatisfy { $0 <= 14 * 16_000 })
        #expect(abs(first[0] - 164_000) < 5_000)
        #expect(try await subject.text(of: audio + silence(0.5), speech: speech) == "Teil 1 Teil 2 Teil 4")
        #expect(try await subject.text(of: tone(.user, 2), speech: UUID()) == "Teil 5")
    }

    @Test func theAudioIsAWaveFile() {
        let wave = QwenQuestion.wave([0, 1, -1, 2])
        #expect(wave.count == 52)
        #expect(String(decoding: wave.prefix(4), as: UTF8.self) == "RIFF")
        #expect(Array(wave.suffix(8)) == [0, 0, 0xFF, 0x7F, 1, 0x80, 0xFF, 0x7F])
    }

    @Test func germanAndEnglishAreAlwaysAmongTheLanguages() {
        #expect(QwenLanguage.ofUser(["de-DE", "en-US"]) == ["German", "English"])
        #expect(QwenLanguage.ofUser(["en-GB"]) == ["English", "German"])
        #expect(QwenLanguage.ofUser(["fr-FR", "la"]) == ["French", "German", "English"])
        #expect(QwenLanguage.ofUser([]) == ["German", "English"])
    }
}
