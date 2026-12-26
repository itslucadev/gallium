import Hearing
import Synchronization
import Testing

@testable import HearingLive

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PatientHearingTests {
    private final class Undecided: Sendable {
        private let value = Mutex(true)
        var isTrue: Bool { value.withLock { $0 } }
        func decide() { value.withLock { $0 = false } }
    }

    private let fake = FakeUtteranceSource()
    private let undecided = Undecided()
    private let hearing: PatientHearing

    init() {
        hearing = PatientHearing(hearing: fake, checkingEvery: .milliseconds(1)) { [undecided] in undecided.isTrue }
    }

    @Test func startsAtOnceWhenTheUserHasDecided() {
        undecided.decide()
        _ = hearing.start()
        #expect(fake.isListening)
    }

    @Test func waitsForTheDecision() async throws {
        let events = hearing.start()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!fake.isListening)
        undecided.decide()
        try await until { [fake] in fake.isListening }
        withExtendedLifetime(events) {}
    }

    @Test func theTalkKeyEndsTheWait() async throws {
        let events = hearing.start()
        await hearing.talk(true)
        try await until { [fake] in fake.isListening }
        #expect(fake.commands == [.talk(true)])
        withExtendedLifetime(events) {}
    }

    @Test func theMicrophoneSwitchArrivesWithoutEndingTheWait() async {
        let events = hearing.start()
        await hearing.setMicrophone(isOff: true)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!fake.isListening)
        #expect(fake.commands == [.setMicrophone(isOff: true)])
        withExtendedLifetime(events) {}
    }

    @Test func onlyAChangeToAlwaysOnEndsTheWait() async throws {
        let events = hearing.start()
        await hearing.setMode(.always)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!fake.isListening)
        await hearing.setMode(.whileKeyHeld)
        await hearing.setMode(.always)
        try await until { [fake] in fake.isListening }
        withExtendedLifetime(events) {}
    }

    @Test func neverStartsAfterAStop() async {
        let events = hearing.start()
        await hearing.stop()
        undecided.decide()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!fake.isListening)
        withExtendedLifetime(events) {}
    }
}
