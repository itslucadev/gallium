import Core
import Decider
import Foundation
import Hearing
import Session
import Testing

@testable import SessionLive

@Suite(.timeLimit(.minutes(1))) struct InquiryTests {
    // MARK: Click, key and timeout

    @Test(arguments: [true, false]) func aClickAnswersTheConfirmation(isYes: Bool) async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        #expect(world.now.answerBy != nil)
        await world.session.send(.confirm(UUID(), true))
        #expect(world.now.confirmation?.id == id, "another id answers nothing")
        await world.session.send(.confirm(id, isYes))
        #expect(await reply.value == isYes)
        await world.shows { $0.confirmation == nil && $0.answerBy == nil }
        #expect(world.now.state == .working)
    }

    @Test func aTimeoutIsANo() async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation(isAnswerable: false)
        await world.clock.finish(world.rules.confirmationWaits)
        #expect(await reply.value == false)
        await world.session.send(.confirm(id, true))
        await world.shows { $0.confirmation == nil }
    }

    @Test func withoutARequestNobodyIsAsked() async {
        let world = await World()
        #expect(await world.contact.confirm(Confirmation(kind: .pay, target: "Pay")) == false)
        #expect(await world.contact.ask("Which one?") == nil)
        #expect(await SessionContact().confirm(Confirmation(kind: .pay, target: "Pay")) == false)
    }

    @Test func twoConfirmationsWaitForEachOther() async {
        let world = await World()
        _ = await world.startTask()
        let (first, reply) = await world.startConfirmation()
        let other = Confirmation(kind: .delete, target: "Delete")
        let second = Task { await world.contact.confirm(other) }
        await until { world.now.confirmation?.id == first }
        await world.settle()
        await world.session.send(.confirm(other.id, true))
        #expect(world.now.confirmation?.id == first, "not on the screen yet")
        await world.session.send(.confirm(first, true))
        await world.shows { $0.confirmation?.id == other.id }
        await world.session.send(.confirm(other.id, false))
        #expect(await reply.value)
        #expect(await second.value == false)
    }

    // MARK: Races

    @Test func stoppingDuringAConfirmationIsANo() async {
        let world = await World()
        let run = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        await world.session.send(.stop)
        #expect(await reply.value == false)
        await until { run.isCancelled }
        await world.session.send(.confirm(id, true))
        await world.shows { $0.confirmation == nil && $0.state == .idle }
    }

    @Test func aStopRightAfterTheYesStillCounts() async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        // Both before the pilot gets to run again.
        await world.session.yesThenStop(id)
        #expect(await reply.value == false)
    }

    @Test func aCancelledPilotTakesItsConfirmationBack() async {
        let world = await World()
        _ = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        reply.cancel()
        #expect(await reply.value == false)
        await world.shows { $0.confirmation == nil }
    }

    @Test func aCorrectionDuringAConfirmationIsANo() async {
        let world = await World()
        _ = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        await world.type("use the other address")
        #expect(await reply.value == false)
        #expect(await world.run(2).lastMessage.hasSuffix("use the other address"))
        #expect(world.now.confirmation == nil)
    }

    // MARK: Yes and no by voice

    @Test(arguments: ["Yes.", "yes please", "Send it!", "Ja.", "Ja, bitte.", "ja, abschicken"])
    func aClearYesConfirms(words: String) async {
        let world = await World()
        _ = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        await world.say(words)
        #expect(await reply.value)
        await world.shows(.working)
        #expect(world.decider.requests.count == 1, "only the task itself was decided")
        #expect(world.pilot.runs.count == 1)
    }

    @Test(arguments: [
        "No.", "Nein!", "nein danke", "lieber nicht", "maybe", "yes but not now", "ja nein", "jaja", "okay",
        "delete it",
    ])
    func everythingElseIsANo(words: String) async {
        let world = await World()
        _ = await world.startTask()
        world.decider.answer(.ignore)
        let (_, reply) = await world.startConfirmation()
        await world.say(words)
        #expect(await reply.value == false)
        #expect(world.pilot.runs.count == 1)
    }

    @Test func aSpokenStopEndsTheTaskToo() async {
        let world = await World()
        let run = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        await world.say("Stopp!", in: german)
        #expect(await reply.value == false)
        await until { run.isCancelled }
        await world.shows(.idle)
    }

    @Test func aYesThatBeganBeforeTheQuestionDoesNotCount() async {
        let world = await World()
        _ = await world.startTask()
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        let (id, reply) = await world.startConfirmation()
        await world.says("yes")
        #expect(world.now.confirmation?.id == id)
        // Said again, it does.
        await world.say("yes")
        #expect(await reply.value)
    }

    @Test func aYesFasterThanAnyoneCanReadDoesNotCount() async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation(isAnswerable: false)
        await world.say("yes")
        await world.type("yes")
        #expect(world.now.confirmation?.id == id)
        await world.session.send(.stop)
        #expect(await reply.value == false)
    }

    @Test func aYesOfUnknownBeginningDoesNotCount() async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        await world.says("yes")
        #expect(world.now.confirmation?.id == id)
        // Not a second sentence after the one that was announced either.
        world.hearing.send(.speechStarted)
        world.hearing.send(.utterance(Utterance(text: "hm", isFinal: false)))
        await world.says("yes")
        #expect(world.now.confirmation?.id == id)
        await world.session.send(.stop)
        #expect(await reply.value == false)
    }

    @Test func aYesToAnEarlierConfirmationDoesNotCountForTheNext() async {
        let world = await World()
        _ = await world.startTask()
        let (first, reply) = await world.startConfirmation()
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        await world.session.send(.confirm(first, false))
        #expect(await reply.value == false)
        let (second, next) = await world.startConfirmation(.pay)
        await world.says("yes")
        #expect(world.now.confirmation?.id == second)
        await world.session.send(.stop)
        #expect(await next.value == false)
    }

    @Test func galliumsOwnVoiceNeverConfirms() async {
        let world = await World(voiceOff: false)
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        let question = await world.spoken(1)
        await until { question.isComplete }
        #expect(question.text == "Shall I send this: “Senden”?")
        question.send(.started)
        await world.shows(.speaking)

        await world.say("yes")
        await until { world.voice.stops == 1 }
        #expect(world.now.confirmation?.id == id, "said while Gallium was speaking")
        await world.shows { $0.wasYesIgnored }
        await world.say("yes")
        #expect(world.now.confirmation?.id == id, "could still be the echo")
        world.clock.advance(world.rules.echoTail)
        await world.say("yes")
        #expect(await reply.value)
    }

    @Test func theMeasuredBeginningCounts() async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        // Hearing reports it now, but the first word came before anyone could have read the question.
        await world.say("yes", began: world.clock.now - .milliseconds(1), voice: .confirmed)
        #expect(world.now.confirmation?.id == id)
        await world.say("yes", began: world.clock.now, voice: .confirmed)
        #expect(await reply.value)
    }

    @Test func aLateReportOfTheOwnVoiceNeverConfirms() async {
        let world = await World(voiceOff: false)
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        let question = await world.spoken(1)
        question.send(.started)
        await world.shows(.speaking)
        let whileSpeaking = world.clock.now
        question.finish()
        await world.shows(.working)
        world.clock.advance(world.rules.echoTail)
        await world.say("yes", began: whileSpeaking, voice: .confirmed)
        #expect(world.now.confirmation?.id == id)
        await world.session.send(.stop)
        #expect(await reply.value == false)
    }

    @Test(arguments: [VoiceMatch.tooShort, .rejected])
    func aVoiceNobodyCanVouchForNeverConfirms(voice: VoiceMatch) async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        await world.say("yes", began: world.clock.now, voice: voice)
        #expect(world.now.confirmation?.id == id)
        await world.shows { $0.wasYesIgnored }
        // With the talk key held, the voice is not checked.
        await world.session.send(.talk(true))
        await world.say("yes", began: world.clock.now, voice: .notChecked)
        #expect(await reply.value)
        await world.shows { !$0.wasYesIgnored }
    }

    @Test(arguments: [VoiceMatch.tooShort, .rejected])
    func anyVoiceMaySayNoAndStop(voice: VoiceMatch) async {
        let world = await World()
        let run = await world.startTask()
        let (_, reply) = await world.startConfirmation()
        await world.say("nein", began: world.clock.now, voice: voice)
        #expect(await reply.value == false)
        #expect(!run.isCancelled)
        await world.say("stop", began: world.clock.now, voice: voice)
        await world.shows { $0.outcome == .stopped }
        #expect(run.isCancelled)
    }

    @Test func withTheMicOffNoVoiceConfirms() async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        world.hearing.send(.speechStarted)
        await world.session.send(.micOff(true))
        world.hearing.send(.utterance(Utterance(text: "yes", isFinal: true)))
        await world.settle()
        #expect(world.now.confirmation?.id == id)
        await world.session.send(.confirm(id, true))
        #expect(await reply.value)
    }

    @Test(arguments: ["yes", "Ja, mach das"]) func aTypedYesNeverConfirms(text: String) async {
        let world = await World()
        _ = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        await world.type(text)
        #expect(world.now.confirmation?.id == id && world.now.wasYesIgnored)
        await world.type("no")
        #expect(await reply.value == false)
    }

    // MARK: Questions

    @Test func aTypedAnswerReachesThePilot() async {
        let world = await World()
        let run = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question == "Which Anna?" && $0.answerBy == nil }
        await world.type("Anna Berg")
        #expect(await answer.value?.text == "Anna Berg")
        await world.shows { $0.question == nil }
        #expect(world.pilot.runs.count == 1)
        run.send(.text("Fine."))
        await world.shows { $0.entries.count == 4 }
        #expect(world.lines == ["write a mail to Anna", "Which Anna?", "Anna Berg", "Fine."])
    }

    @Test func aSpokenAnswerIsJudgedFirst() async {
        let world = await World()
        _ = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question != nil }
        world.clock.advance(world.rules.reactionTime)
        world.decider.answer { Decision($0.text == "Anna Berg" ? .chat : .ignore, source: .model) }
        await world.say("dinner is ready")
        await until { world.decider.requests.count == 2 }
        await world.shows(.working)
        #expect(world.now.question != nil)
        await world.say("Anna Berg")
        #expect(await answer.value?.text == "Anna Berg")
        #expect(world.decider.requests.last?.origin == .reply)
        #expect(world.decider.requests.last?.lastAnswer == "Which Anna?")
    }

    /// The answer counts, but from then on the task is only as trusted as the voice.
    @Test(arguments: VoiceMatch.allCases)
    func everyVoiceMayAnswerAQuestion(voice: VoiceMatch) async {
        let world = await World()
        let run = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question != nil }
        world.clock.advance(world.rules.reactionTime)
        await world.say("Anna Berg", began: world.clock.now, voice: voice)
        let trust: Trust = [.confirmed, .notChecked].contains(voice) ? .trusted : .untrusted
        #expect(await answer.value == UserAnswer("Anna Berg", trust: trust))
        #expect(!run.isCancelled)
        #expect(world.pilot.runs.count == 1)

        await world.type("and copy Tom")
        #expect(await world.run(2).trust == trust)
    }

    /// Without the decision model nobody knows whether somebody else meant Gallium.
    @Test func anUnknownVoiceAnswersNothingWithoutTheDecisionModel() async {
        let world = await World()
        _ = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question != nil }
        world.clock.advance(world.rules.reactionTime)
        world.decider.answer { .undecided($0.origin) }
        await world.say("dinner is ready", began: world.clock.now, voice: .rejected)
        await world.shows { $0.wasAnswerIgnored }
        #expect(world.now.question == "Which Anna?")
        await world.say("Anna Berg", began: world.clock.now, voice: .confirmed)
        #expect(await answer.value == UserAnswer("Anna Berg", trust: .trusted))
    }

    @Test func aConfirmedVoiceAnswers() async {
        let world = await World()
        _ = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question != nil }
        world.clock.advance(world.rules.reactionTime)
        await world.say("Anna Berg from work", began: world.clock.now, voice: .confirmed)
        #expect(await answer.value?.text == "Anna Berg from work")
    }

    /// Said before the question was there, so it is no answer to it, but a request like any other.
    @Test func speechFromBeforeAQuestionIsACorrection() async {
        let world = await World()
        let run = await world.startTask()
        let (gate, open) = AsyncStream<Void>.makeStream()
        world.decider.answer { _ in
            for await _ in gate { break }
            return Decision(.mainModel, source: .model)
        }
        await world.say("Anna Berg", began: world.clock.now, voice: .tooShort)
        await until { world.decider.requests.count == 2 }
        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question != nil }
        open.yield()
        #expect(await world.run(2).trust == .untrusted)
        #expect(await answer.value == nil)
        #expect(run.isCancelled)
    }

    @Test(arguments: [VoiceMatch.tooShort, .rejected])
    func everyVoiceMayGiveOrdersIfGalliumIsMeant(voice: VoiceMatch) async {
        let world = await World()
        world.decider.answer { Decision($0.text == "open Notes" ? .mainModel : .ignore, source: .model) }
        await world.say("dinner is ready", began: world.clock.now, voice: voice)
        await until { world.decider.requests.count == 1 }
        await world.shows(.idle)
        #expect(world.pilot.runs.isEmpty)
        await world.say("open Notes", began: world.clock.now, voice: voice)
        #expect(await world.run(1).trust == .untrusted)
        #expect(world.decider.requests.map(\.origin) == [.speech, .speech])
        #expect(world.lines == ["open Notes"])
    }

    /// The conversation in the room goes on while Gallium waits for a yes.
    @Test func talkOfOthersDoesNotDeclineAConfirmation() async {
        let world = await World()
        let run = await world.startTask()
        let (id, reply) = await world.startConfirmation()
        world.decider.answer { Decision($0.text == "dinner is ready" ? .ignore : .mainModel, source: .model) }
        await world.say("dinner is ready", began: world.clock.now, voice: .rejected)
        await until { world.decider.requests.count == 2 }
        await world.settle()
        #expect(world.now.confirmation?.id == id)
        #expect(!run.isCancelled)
        // Meant for Gallium it is a correction, and the step is not done.
        await world.say("send it to Tom instead", began: world.clock.now, voice: .rejected)
        #expect(await reply.value == false)
        #expect(await world.run(2).trust == .untrusted)
    }

    /// Its own voice gets through now and then, badly understood. A person with other words does as well.
    @Test func theMisheardOwnVoiceIsNoPerson() async {
        let world = await World(voiceOff: false)
        _ = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna, Berg or Klein?") }
        await world.shows { $0.question != nil }
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        await world.say("which hammer berg or klein", began: world.clock.now, voice: .rejected)
        await world.settle()
        #expect(world.decider.requests.count == 1)
        #expect(world.now.question != nil)

        await world.say("forget it and open the calendar", began: world.clock.now, voice: .rejected)
        #expect(await world.run(2).trust == .untrusted)
        #expect(await answer.value == nil)
    }

    @Test func theEchoOfAQuestionIsNoAnswer() async {
        let world = await World(voiceOff: false)
        _ = await world.startTask()
        let answer = Task { await world.contact.ask("Which Anna, Berg or Klein?") }
        await world.shows { $0.question != nil }
        world.clock.advance(world.rules.reactionTime)
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        await world.say("Which Anna? Berg")
        await world.settle()
        #expect(world.now.question != nil)
        #expect(world.decider.requests.count == 1)
        await world.clock.finish(world.rules.questionWaits)
        #expect(await answer.value == nil)
    }
}

extension LiveSession {
    fileprivate func yesThenStop(_ id: UUID) {
        confirm(id, true)
        stop()
    }
}
