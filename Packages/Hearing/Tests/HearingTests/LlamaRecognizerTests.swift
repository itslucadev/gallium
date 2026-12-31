import Foundation
import Synchronization
import Testing

@testable import HearingLive

@Suite struct LlamaRecognizerTests {
    /// Every piece fits into what the program can hold, and what was understood once is not asked for again.
    @Test func longSpeechIsHeardInPieces() async throws {
        let lengths = Mutex<[Int]>([])
        let subject = LlamaRecognizer { wave, _ in
            let count = lengths.withLock { all in
                all.append((wave.count - 44) / 2)
                return all.count
            }
            return " Teil \(count)\n"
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

    @Test func anAnswerCannotGoOnForEver() async throws {
        let subject = LlamaRecognizer { wave, longest in "\(wave.count) \(longest)" }
        #expect(try await subject.text(of: silence(2), speech: UUID()) == "64044 40")
        // Very short audio is filled up.
        #expect(try await subject.text(of: [0], speech: UUID()) == "16044 28")
    }

    @Test func theNotesOfTheModelAreNoWords() async throws {
        for (answer, text) in [("language German<asr_text>Neuer Tab.", "Neuer Tab."), ("language None<asr_text>", "")] {
            #expect(try await LlamaRecognizer { _, _ in answer }.text(of: silence(1), speech: UUID()) == text)
        }
    }

    @Test func theAudioIsAWaveFile() {
        let wave = LlamaRecognizer.wave([0, 1, -1, 2])
        #expect(wave.count == 52)
        #expect(String(decoding: wave.prefix(4), as: UTF8.self) == "RIFF")
        #expect(Array(wave.suffix(8)) == [0, 0, 0xFF, 0x7F, 1, 0x80, 0xFF, 0x7F])
    }
}
