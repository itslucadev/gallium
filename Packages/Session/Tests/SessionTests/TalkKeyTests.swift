import Core
import Decider
import Hearing
import Session
import Store
import Testing

@testable import SessionLive

/// The talk key while the microphone is switched off.
@Suite(.timeLimit(.minutes(1)))
struct TalkKeyTests {
    @Test func opensTheMicrophoneOnlyWhileHeld() async {
        let world = await World(micOff: true)
        #expect(world.hearing.isReady && !world.hearing.isListening)
        world.hearing.send(.ready)
        await world.shows { $0.hearing == .ready }

        await world.session.send(.talk(true))
        #expect(world.hearing.isListening)
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        await world.session.send(.talk(false))
        #expect(!world.hearing.isListening)
        await world.says("open Notes")
        _ = await world.run(1)
        #expect(world.decider.requests.map(\.origin) == [.hotkey])
        #expect(world.now.switches.micOff)
        #expect(world.settings.current.switches.micOff)
    }

    /// A short word may be noticed only after the key went up.
    @Test func speechNoticedAfterTheKeyStillCounts() async {
        let world = await World(micOff: true)
        await world.session.send(.talk(true))
        await world.session.send(.talk(false))
        await world.say("open Notes")
        _ = await world.run(1)
        #expect(world.decider.requests.map(\.origin) == [.hotkey])
    }

    @Test func switchingOffEndsTheHoldAndForgetsWhatWasSaid() async {
        let world = await World()
        await world.session.send(.talk(true))
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        await world.session.send(.micOff(true))
        #expect(!world.hearing.isListening)
        await world.shows { $0.state == .idle && $0.heard == nil }
        await world.session.send(.talk(false))
        #expect(!world.hearing.isListening)
        #expect(world.hearing.isReady)
    }

    @Test func switchingOnWhileHeldGoesOn() async {
        let world = await World(micOff: true)
        await world.session.send(.talk(true))
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        await world.session.send(.micOff(false))
        #expect(world.now.state == .listening)
        await world.session.send(.talk(false))
        await world.says("open Notes")
        _ = await world.run(1)
        #expect(world.decider.requests.map(\.origin) == [.hotkey])
        #expect(world.hearing.isListening)
    }

    @Test func aYesWithTheKeyConfirms() async {
        let world = await World(micOff: true)
        _ = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        await world.session.send(.talk(true))
        await world.say("yes", began: world.clock.now, voice: .notChecked)
        #expect(await reply.value)
        await world.session.send(.talk(false))
        #expect(!world.hearing.isListening)
    }

    @Test func duringADictationTheKeyMeansGallium() async {
        let world = await World()
        world.hearing.change { $0.pause = .dictation }
        await world.shows(.paused)
        await world.session.send(.talk(true))
        await world.say("open Notes")
        _ = await world.run(1)
        #expect(world.decider.requests.map(\.origin) == [.hotkey])
        await world.session.send(.talk(false))
        await world.session.send(.stop)

        _ = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        await world.session.send(.talk(true))
        await world.say("yes", began: world.clock.now, voice: .notChecked)
        #expect(await reply.value)
    }

    /// With the switch off there is no other way to try again.
    @Test func theKeyTriesAgainAfterAFailure() async {
        let hearing = BrokenHearing()
        var settings = AppSettings()
        settings.switches = Switches(micOff: true, voiceOff: true)
        let session = LiveSession(
            SessionParts(
                hearing: hearing, decider: TestDecider(), pilot: TestPilot(), voice: TestVoice(),
                settings: FakeSettingsStore(settings), contact: SessionContact(),
                mainModel: { throw Problem.notSignedIn(service: "test") }),
            measure: { _ in })
        await session.start()
        await failure(of: session)
        #expect(hearing.starts == 1)
        await session.send(.talk(true))
        #expect(hearing.starts == 2)
        await failure(of: session)
        await session.send(.talk(false))
        #expect(hearing.starts == 2)
    }

    private func failure(of session: LiveSession) async {
        for await snapshot in session.snapshots() {
            if case .failed = snapshot.hearing { return }
        }
    }

    /// Hearing was ended from outside, as when Gallium quits.
    @Test func theKeyOpensNothingAfterTheEnd() async {
        let world = await World(micOff: true)
        await world.hearing.stop()
        await world.shows { if case .failed = $0.hearing { true } else { false } }
        await world.session.send(.talk(true))
        #expect(!world.hearing.isListening)
    }
}
