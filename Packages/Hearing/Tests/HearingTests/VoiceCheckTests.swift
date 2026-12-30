import Foundation
import Hearing
import Testing

@testable import HearingLive

@Suite struct VoiceCheckTests {
    /// Always this close to the enrolled voice.
    private struct Score: VoiceEmbedder {
        let score: Float
        func embedding(of speech: [Float]) async throws -> [Float] { [score, (1 - score * score).squareRoot()] }
    }

    private let print = Voiceprint(microphone: builtIn, embeddings: [[1, 0]])!

    private func match(_ score: Float, seconds: Double) async throws -> VoiceMatch {
        try await VoiceCheck([print], microphone: builtIn, rules: HearingRules())
            .match(silence(seconds), with: Score(score: score))
    }

    @Test(arguments: [0.5, 1, 1.99])
    func shortSpeech(seconds: Double) async throws {
        #expect(try await match(0.36, seconds: seconds) == .confirmed)
        #expect(try await match(0.34, seconds: seconds) == .tooShort)
        #expect(try await match(0.16, seconds: seconds) == .tooShort)
        #expect(try await match(0.14, seconds: seconds) == .rejected)
    }

    @Test(arguments: [2.0, 3, 8])
    func longerSpeech(seconds: Double) async throws {
        #expect(try await match(0.36, seconds: seconds) == .confirmed)
        #expect(try await match(0.34, seconds: seconds) == .tooShort)
        #expect(try await match(0.26, seconds: seconds) == .tooShort)
        #expect(try await match(0.24, seconds: seconds) == .rejected)
    }

    @Test func underHalfASecondNobodyCanTell() async throws {
        #expect(try await match(1, seconds: 0.49) == .tooShort)
        #expect(try await match(-1, seconds: 0.49) == .tooShort)
    }

    /// Every utterance stands alone: what the user said just before does not help whoever speaks next, nor the reverse.
    @Test func theSpeechBeforeChangesNothing() async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        for (index, voice) in [Tone.user, .unclear, .user, .stranger, .unclear].enumerated() {
            ears.audio.hear(tone(voice, 1) + silence(1.5))
            try await until { ears.finals.count == index + 1 }
        }
        #expect(ears.finals.map(\.voice) == [.confirmed, .tooShort, .confirmed, .rejected, .tooShort])
    }

    @Test func voiceprintsOfTheFirstVersionStillWork() async throws {
        let old = Data(#"[{"microphone":{"id":"built-in","name":"MacBook Microphone"},"direction":[1,0]}]"#.utf8)
        let prints = try JSONDecoder().decode([Voiceprint].self, from: old)
        #expect(prints.first?.sentences == 1)
        let new = Voiceprint(microphone: headset, embeddings: [[1, 0]])!
        #expect(try JSONDecoder().decode(Voiceprint.self, from: JSONEncoder().encode(new)) == new)

        let ears = Ears(.always, voiceprints: FakeVoiceprintStore(prints + [new]))
        #expect(try await ears.hearing.enrolledMicrophones() == [builtIn, headset])
        #expect(try await ears.hearing.outdatedMicrophones() == [builtIn])
        try await ears.listen()
        #expect(ears.snapshot.voiceID == .enrolled && ears.snapshot.isVoiceprintOld)
        ears.audio.hear(tone(.user, 3) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .confirmed)

        // Only the voiceprint that is used counts.
        let other = Ears(
            .always, audio: FakeAudioSystem(microphone: headset), voiceprints: FakeVoiceprintStore(prints + [new]))
        try await other.listen()
        #expect(other.snapshot.voiceID == .enrolled && !other.snapshot.isVoiceprintOld)
    }
}
