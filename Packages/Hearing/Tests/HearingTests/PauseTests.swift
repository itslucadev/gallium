import Foundation
import Hearing
import Testing

@testable import HearingLive

/// What was said is told as soon as somebody pauses, long before the speech is over.
@Suite struct PauseTests {
    @Test func aPauseTellsWhatWasSaidAndTheFinalTextIsTheSame() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(silence(1) + tone(.user, 1.5) + silence(0.3))
        try await until { !ears.pauses.isEmpty }
        #expect(ears.finals.isEmpty)
        let recognized = ears.models.calls.recognized.withLock { $0.count }
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 }
        let pause = try #require(ears.pauses.last)
        #expect(ears.finals[0].text == pause.text)
        #expect(ears.finals[0].id == pause.id)
        // Nothing was said since, so nothing is recognized again.
        #expect(ears.models.calls.recognized.withLock { $0.count } == recognized)
    }

    @Test func whoGoesOnAfterAPauseGetsANewText() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(silence(1) + tone(.user, 1) + silence(0.4))
        try await until { !ears.pauses.isEmpty }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(Set(ears.utterances.map(\.id)).count == 1)
        let first = try #require(ears.pauses.first)
        #expect(ears.finals[0].text != first.text)
    }

    /// Words too quiet to end the pause still count: an old text must never pass for all that was said.
    @Test func whatIsSaidQuietlyAfterAPauseIsNotLost() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(silence(1) + tone(.user, 1.5, level: 0.6) + silence(0.4))
        try await until { !ears.pauses.isEmpty }
        // Below what counts as loud next to the words before it, but voice detection hears it.
        ears.audio.hear(tone(.user, 0.8, level: 0.033) + silence(1.5))
        try await until { ears.finals.count == 1 }
        let first = try #require(ears.pauses.first)
        #expect(ears.finals[0].text != first.text)
    }

    /// With noise as loud as in a car, voice detection alone tells the pause.
    @Test func aLoudRoomChangesNothing() async throws {
        func noise(_ seconds: Double) -> [Float] { silence(seconds).map { _ in Float.random(in: -0.03...0.03) } }
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(noise(1) + zip(tone(.user, 2), noise(2)).map(+) + noise(0.6))
        try await until { !ears.pauses.isEmpty }
        #expect(ears.finals.isEmpty)
        ears.audio.hear(noise(1))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].text == ears.pauses.last?.text)
    }

    /// What comes before the end may be acted on, so a video nobody can tell from a person must wait for the end.
    @Test func nothingIsToldEarlyThatTheMacMayHavePlayed() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true), voiceprints: .user())
        try await ears.listen()
        ears.audio.hear(silence(1) + tone(.unclear, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.utterances.count == 1)
    }
}

extension Ears {
    fileprivate var pauses: [Utterance] { utterances.filter(\.isPause) }
}
