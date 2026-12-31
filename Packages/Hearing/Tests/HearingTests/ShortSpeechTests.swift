import Foundation
import Hearing
import Testing

@testable import HearingLive

@Suite struct ShortSpeechTests {
    /// Answers for no clip, the first and the second one. Nil fails.
    private struct Answers: SpeechRecognizer {
        let all: [Recognition?]
        /// Of the first clip.
        var delay = Duration.zero

        func text(of audio: [Float], speech: UUID) async throws -> String { "" }
        func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
            if clip == [1], delay > .zero { try await Task.sleep(for: delay) }
            guard let answer = all[clip.map { Int($0[0]) } ?? 0] else { throw TimedOut() }
            return answer
        }
    }

    private func best(_ plain: (String, Float), _ clips: (String, Float)?...) async throws -> String {
        let all = [plain] + clips
        let answers = Answers(all: all.map { $0.map { Recognition(text: $0.0, confidence: $0.1) } })
        return try await ShortSpeech.text(of: [], after: [[1], [2]], with: answers, patience: .seconds(60))
    }

    @Test func theSurestWins() async throws {
        #expect(try await best(("a", 0.5), ("b", 0.8), ("c", 0.7)) == "b")
        #expect(try await best(("a", 0.5), ("b", 0.6), ("c", 0.7)) == "c")
        #expect(try await best(("a", 0.9), ("b", 0.6), ("c", 0.7)) == "a")
    }

    @Test func withoutHelpWinsWhenItIsAsSure() async throws {
        #expect(try await best(("a", 0.8), ("b", 0.8), ("c", 0.8)) == "a")
    }

    @Test func nothingStaysNothing() async throws {
        #expect(try await best(("", 0), ("b", 1), ("c", 1)) == "")
        #expect(try await best((".", 0.1), ("b", 1), ("c", 1)) == ".")
        #expect(try await best(("a", 0.2), ("", 1), ("...", 1)) == "a")
    }

    @Test func aClipThatFailsChangesNothing() async throws {
        #expect(try await best(("a", 0.5), nil, ("c", 0.7)) == "c")
        #expect(try await best(("a", 0.5), nil, nil) == "a")
    }

    /// Both clips or none: after the first one alone everything would sound like its language.
    @Test func aBusyMacDoesNotWaitForTheClips() async throws {
        let all = ["a", "b", "c"].enumerated().map { Recognition(text: $1, confidence: 0.5 + Float($0) / 10) }
        let never = try await ShortSpeech.text(of: [], after: [[1], [2]], with: Answers(all: all), patience: .zero)
        #expect(never == "a")
        let slow = Answers(all: all, delay: .milliseconds(1_100))
        #expect(try await ShortSpeech.text(of: [], after: [[1], [2]], with: slow, patience: .seconds(1)) == "a")
    }

    /// A busy Mac took up to 330 ms for both clips. The quiet that ends speech pays for them.
    @Test func theClipsFitIntoTheQuietThatEndsSpeech() {
        let rules = HearingRules()
        let quiet = Double(rules.pauseEndsSpeech - rules.pauseIsNoticedAfter) / Double(HearingRules.sampleRate)
        #expect(rules.patienceForClips >= .milliseconds(400))
        #expect(rules.patienceForClips + .milliseconds(150) <= .seconds(quiet))
    }

    @Test func onlyTheEndOfShortSpeechIsHeardAfterTheClips() async throws {
        var rules = HearingRules()
        rules.patienceForClips = .seconds(60)
        let ears = Ears(.always, models: FakeModels(clips: FakeClips()), rules: rules)
        try await ears.listen()
        ears.audio.hear(tone(.user, 1.2) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].text == "after a clip")
        #expect(ears.models.calls.afterClip.withLock { $0 } == 2)

        ears.audio.hear(tone(.user, 2) + silence(1.5))
        try await until { ears.finals.count == 2 }
        #expect(ears.finals[1].text.hasPrefix("heard"))
        #expect(ears.utterances.filter { !$0.isFinal }.allSatisfy { $0.text.hasPrefix("heard") })
        #expect(ears.models.calls.afterClip.withLock { $0 } == 2)
    }

    /// A clip and a long silence would not fit into what the recognizer hears at once.
    @Test func aShortWordInALongHoldIsHeardAlone() async throws {
        let ears = Ears(.whileKeyHeld, models: FakeModels(clips: FakeClips()))
        await ears.start()
        await ears.hearing.talk(true)
        try await until { !ears.audio.open.isEmpty }
        ears.audio.hear(silence(11) + tone(.user, 1) + silence(0.5))
        try await ears.processed(12.5)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].text.hasPrefix("heard"))
        #expect(ears.models.calls.afterClip.withLock { $0 } == 0)
    }
}
