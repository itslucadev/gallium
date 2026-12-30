import Core
import Foundation
import Hearing
import Testing

@testable import SessionLive

/// Someone speaks while Gallium speaks or works.
@Suite struct TalkingOverTests {
    /// An answer that is being spoken.
    private func speaking() async -> (World, TestPilot.Run, TestVoice.Spoken) {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let run = await world.run(1)
        run.send(.text("Copper is a metal. "))
        let spoken = await world.spoken(1)
        spoken.send(.started)
        await world.shows(.speaking)
        return (world, run, spoken)
    }

    private func utter(
        _ world: World, _ text: String, id: UUID = UUID(), isPause: Bool = false, isFinal: Bool = false,
        voice: VoiceMatch = .confirmed
    ) async {
        world.hearing.send(
            .utterance(Utterance(id: id, text: text, isFinal: isFinal, isPause: isPause, voice: voice)))
        await world.heardEverything()
    }

    @Test func theFirstSoundOfAVoiceSilencesGallium() async {
        let (world, _, _) = await speaking()
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        #expect(world.voice.isHeld)
        #expect(world.voice.stops == 0, "it may be nothing")
    }

    @Test func aCoughEndsNoAnswer() async {
        let (world, run, spoken) = await speaking()
        world.hearing.send(.speechStarted)
        await world.heardEverything()
        world.hearing.send(.speechDiscarded)
        await world.shows(.speaking)
        #expect(!world.voice.isHeld && world.voice.stops == 0)
        run.send(.text("It conducts."))
        await until { spoken.text.hasSuffix("It conducts.") }
        #expect(!run.isCancelled)
    }

    @Test func anotherPersonEndsNoAnswer() async {
        let (world, _, _) = await speaking()
        world.decider.answer(.ignore)
        world.hearing.send(.speechStarted)
        await utter(world, "dinner is", voice: .rejected)
        #expect(world.voice.isHeld)
        await utter(world, "dinner is ready", isFinal: true, voice: .rejected)
        await until { !world.voice.isHeld }
        await world.shows(.speaking)
        #expect(world.voice.stops == 0)
    }

    /// Whoever talks for long has forgotten the answer.
    @Test func theAnswerDoesNotWaitForever() async {
        let (world, _, _) = await speaking()
        world.hearing.send(.speechStarted)
        await world.heardEverything()
        world.clock.advance(world.rules.voiceWaits + .seconds(1))
        world.hearing.send(.speechDiscarded)
        await until { world.voice.stops == 1 }
        #expect(world.now.state != .speaking)
    }

    @Test func theFirstWordsOfTheUserEndTheAnswer() async {
        let (world, run, _) = await speaking()
        world.hearing.send(.speechStarted)
        await utter(world, "No that")
        await until { world.voice.stops == 1 }
        run.send(.text("It conducts."))
        await world.settle()
        #expect(world.voice.spoken.count == 1, "the rest is text")
        #expect(!run.isCancelled, "nobody asked for anything yet")
    }

    @Test func listeningSoundsEndNoAnswer() async {
        let (world, _, _) = await speaking()
        world.decider.answer(.ignore)
        world.hearing.send(.speechStarted)
        await utter(world, "Mhm, okay.", isFinal: true)
        await until { !world.voice.isHeld }
        #expect(world.voice.stops == 0)
    }

    @Test func itsOwnEchoEndsNoAnswer() async {
        let (world, _, _) = await speaking()
        world.hearing.send(.speechStarted)
        await utter(world, "copper is a", isPause: true, voice: .notChecked)
        await utter(world, "copper is a metal", isFinal: true, voice: .notChecked)
        await until { !world.voice.isHeld }
        #expect(world.voice.stops == 0)
    }

    @Test(arguments: [VoiceMatch.confirmed, .tooShort, .rejected])
    func stopCountsBeforeTheEndOfSpeech(voice: VoiceMatch) async {
        let world = await World()
        let run = await world.startTask()
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "Stopp", id: id, voice: voice)
        #expect(!run.isCancelled, "it may be the beginning of something else")
        await utter(world, "Stopp", id: id, isPause: true, voice: voice)
        await until { run.isCancelled }
        #expect(world.now.outcome == .stopped)
        await utter(world, "Stopp.", id: id, isFinal: true, voice: voice)
        await world.settle()
        #expect(world.now.outcome == .stopped && world.now.state == .idle)
        #expect(world.pilot.runs.count == 1)
    }

    @Test(arguments: ["Statement.", "Stoppen das Lied bitte"]) func aStopThatIsMisheardLaterStillCounts(text: String)
        async
    {
        let world = await World()
        let run = await world.startTask()
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "Stop it.", id: id, voice: .rejected)
        await utter(world, text, id: id, isPause: true, voice: .rejected)
        #expect(run.isCancelled == (text == "Statement."), "more words are something else")
        await utter(world, text, id: id, isFinal: true, voice: .rejected)
        await world.settle()
        #expect(world.pilot.runs.count == (text == "Statement." ? 1 : 2))
    }

    /// The first words end the answer. What the task says next must not begin over the rest of the sentence.
    @Test(arguments: [true, false]) func nothingIsSpokenOverWhoStillSpeaks(isHeld: Bool) async {
        let (world, run, _) = await speaking()
        let id = UUID()
        if isHeld { await world.session.send(.talk(true)) }
        world.hearing.send(.speechStarted)
        await utter(world, "No that", id: id)
        await until { world.voice.stops == 1 }
        run.send(.text("It conducts."))
        await world.settle()
        #expect(world.voice.isHeld)
        await utter(world, "No that is wrong", id: id, isFinal: true)
        _ = await world.run(2)
        await until("may speak again") { !world.voice.isHeld }
    }

    @Test func aRequestThatBeganInAPauseMaySpeak() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "tell me about copper", id: id, isPause: true)
        _ = await world.run(1)
        #expect(world.voice.isHeld)
        await utter(world, "tell me about copper", id: id, isFinal: true)
        await until("may speak") { !world.voice.isHeld }
    }

    @Test func aStopIsNoEchoAlsoIfGalliumSaidTheWord() async {
        let world = await World(voiceOff: false)
        let run = await world.startTask()
        run.send(.text("Say stop to end it. "))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        world.hearing.send(.speechStarted)
        await utter(world, "Stop", isPause: true, voice: .tooShort)
        await until { run.isCancelled }
    }

    @Test func wordsThatOnlyBeganLikeAStopEndNothing() async {
        let world = await World()
        let run = await world.startTask()
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "Wait", id: id)
        await utter(world, "Wait for the download", id: id)
        world.hearing.send(.speechDiscarded)
        await world.settle()
        #expect(!run.isCancelled)
    }

    @Test func aStopThatIsLostInTheEndStillCounts() async {
        let world = await World()
        let run = await world.startTask()
        world.hearing.send(.speechStarted)
        await utter(world, "Stop.", voice: .tooShort)
        #expect(!run.isCancelled)
        world.hearing.send(.speechDiscarded)
        await until { run.isCancelled }
    }

    @Test func whatFollowsAStopIsARequest() async {
        let world = await World()
        let run = await world.startTask()
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "Stopp", id: id, isPause: true)
        await until { run.isCancelled }
        await utter(world, "Stopp die Musik", id: id, isFinal: true)
        let next = await world.run(2)
        #expect(next.lastMessage.hasSuffix("Stopp die Musik"))
    }

    @Test func aStopSaidTwiceIsNoRequest() async {
        let world = await World()
        let run = await world.startTask()
        let asked = world.decider.requests.count
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "Wait", id: id, isPause: true)
        await until { run.isCancelled }
        await utter(world, "Wait, stop!", id: id, isFinal: true)
        await world.settle()
        #expect(world.decider.requests.count == asked)
        #expect(world.now.outcome == .stopped)
    }

    @Test func aStopAfterBeingQuietStillCounts() async {
        let world = await World()
        let run = await world.startTask()
        let id = UUID()
        world.hearing.send(.speechStarted)
        await utter(world, "Ruhe", id: id, isPause: true)
        #expect(!run.isCancelled)
        await utter(world, "Ruhe. Stopp!", id: id, isFinal: true)
        await until { run.isCancelled }
        #expect(world.now.outcome == .stopped)
    }

    @Test func beingQuietIsNotStopping() async {
        let world = await World(voiceOff: false)
        let run = await world.startTask()
        run.send(.text("I am writing. "))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        await world.say("Sei still!", in: german)
        await until { world.voice.stops == 1 }
        run.send(.acted(openNotes, ToolResult(.done, screen: mail)))
        run.send(.text("Now I send it."))
        await world.settle()
        #expect(!run.isCancelled && world.voice.spoken.count == 1)
    }

    /// A voice that nobody vouches for can end something, but never agree to anything.
    @Test func anEarlyYesIsNoYes() async {
        let world = await World()
        _ = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        world.hearing.send(.speechStarted)
        await utter(world, "yes", isPause: true)
        #expect(world.now.confirmation != nil)
        world.hearing.send(.speechDiscarded)
        await world.heardEverything()
        #expect(world.now.confirmation != nil)
        await world.session.send(.stop)
        #expect(await !reply.value)
    }

    @Test(arguments: ["wait", "stopp", "Nein, stopp!", "Moment mal"])
    func anEarlyStopDuringAConfirmationIsANo(text: String) async {
        let world = await World()
        let run = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        world.hearing.send(.speechStarted)
        await utter(world, text, isPause: true, voice: .tooShort)
        #expect(await !reply.value)
        #expect(run.isCancelled)
    }

    @Test(arguments: [
        "Stopp stopp", "Nein, stopp!", "Halt, stopp.", "Okay stopp", "Gallium, stopp!", "Warte", "Warte mal", "Moment",
        "Wait", "Hold on", "Wait a second", "Hör bitte auf", "Stop, stop, stop!", "Das reicht jetzt",
    ])
    func ordersToStop(text: String) {
        #expect(SpokenWords.isStop(text) && !SpokenWords.isQuiet(text))
        #expect(SpokenWords.consent(text, to: .send) == .no)
    }

    @Test(arguments: ["Sei still", "Ruhe!", "Shut up", "Quiet, please", "Gallium, sei bitte leise", "Hör auf zu reden"])
    func ordersToBeQuiet(text: String) { #expect(SpokenWords.isQuiet(text) && !SpokenWords.isStop(text)) }

    @Test(arguments: [
        "Stopp die Musik", "Stop the timer", "Nein", "Okay", "Warte auf Anna", "Wait for the download", "", "Gallium",
        "Halt den Termin fest", "Leise Musik", "Moment of silence",
    ])
    func noOrders(text: String) { #expect(!SpokenWords.isStop(text) && !SpokenWords.isQuiet(text)) }
}
