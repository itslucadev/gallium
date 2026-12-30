import Core
import Decider
import Foundation
import Hearing
import Session
import Testing

@testable import SessionLive

/// Cards about speech that was not taken, in a running session.
@Suite(.timeLimit(.minutes(1)))
struct SpeechNoticeTests {
    private let call = "Gallium, open the mail"

    /// A session in which this was judged as meant for somebody else.
    private func world(
        after text: String? = nil, _ voice: VoiceMatch = .confirmed
    ) async -> (world: World, card: SpeechNotice?) {
        let world = await World()
        world.decider.answer(.ignore)
        if let text {
            await say(text, voice, in: world)
            if text == call { await world.shows("card") { $0.speechNotice != nil } }
        }
        return (world, world.now.speechNotice)
    }

    private func say(
        _ text: String, _ voice: VoiceMatch = .confirmed, lasting length: Duration = .seconds(2), in world: World
    ) async {
        let count = world.decider.requests.count
        let now = world.clock.now
        world.hearing.send(.speechStarted)
        world.hearing.send(
            .utterance(Utterance(text: text, isFinal: true, began: now - length, ended: now, voice: voice)))
        await until("judged") { world.decider.requests.count > count }
        await world.settle()
    }

    // MARK: Was Gallium meant?

    @Test func ordinaryTalkShowsNothing() async {
        let (world, _) = await world()
        for text in ["pass me the salt", "how was school", "yes", "yes", "go on", "go on"] {
            await say(text, in: world)
            #expect(world.now.speechNotice == nil, "\(text)")
        }
    }

    @Test func aSentenceSaidAgainShowsTheCard() async {
        let (world, _) = await world(after: "open the mail")
        #expect(world.now.speechNotice == nil)
        world.clock.advance(.seconds(5))
        await say("open the mail", in: world)
        #expect(world.now.speechNotice?.kind == .wasGalliumMeant)
        #expect(world.lines.isEmpty, "the words are not shown")
    }

    /// Whoever said it: a click proves a hand and not a voice.
    @Test(arguments: VoiceMatch.allCases) func yesRunsTheWordsOnceAndUntrusted(voice: VoiceMatch) async throws {
        let (world, card) = await world(after: call, voice)
        let id = try #require(card).id
        // The model still thinks that somebody else was meant.
        await world.session.send(.claimSpeech(id))
        await world.session.send(.claimSpeech(id))
        let run = await world.run(1)
        #expect(run.trust == .untrusted)
        #expect(run.lastMessage.contains(call))
        #expect(world.now.speechNotice == nil)
        run.send(.text("Done."))
        run.finish(as: .reached)
        await world.shows { $0.outcome == .done }
        await world.session.send(.claimSpeech(id))
        await world.settle()
        #expect(world.pilot.runs.count == 1)
        #expect(world.lines == [call, "Done."])
    }

    @Test func aDirectActionIsUntrustedToo() async throws {
        let (world, card) = await world(after: call)
        world.decider.answer(.act(openNotes))
        await world.session.send(.claimSpeech(try #require(card).id))
        await world.shows { $0.outcome == .done }
        #expect(world.pilot.trusts == [.untrusted])
    }

    @Test func noForgetsTheWords() async throws {
        let (world, card) = await world(after: call)
        let id = try #require(card).id
        await world.session.send(.closeSpeechNotice(id))
        #expect(world.now.speechNotice == nil)
        #expect(await !world.session.feedback.isHoldingWords)
        await world.session.send(.claimSpeech(id))
        await world.settle()
        #expect(world.pilot.runs.isEmpty)
    }

    @Test func theCardAndTheWordsAreGoneAfter20Seconds() async throws {
        let (world, card) = await world(after: call)
        await world.clock.finish(world.rules.wordsLast)
        await world.shows { $0.speechNotice == nil }
        #expect(await !world.session.feedback.isHoldingWords)
        await world.session.send(.claimSpeech(try #require(card).id))
        await world.settle()
        #expect(world.pilot.runs.isEmpty)
    }

    /// Also without a card, and nobody has to say anything for it.
    @Test func ordinaryWordsAreGoneAfter20Seconds() async {
        let (world, _) = await world(after: "how was school")
        #expect(await world.session.feedback.isHoldingWords)
        await world.clock.finish(world.rules.wordsLast)
        await world.settle()
        #expect(await !world.session.feedback.isHoldingWords)
    }

    @Test func longSpeechIsNotKept() async {
        let (world, _) = await world()
        await say(call, lasting: .seconds(16), in: world)
        #expect(world.now.speechNotice == nil)
        #expect(await !world.session.feedback.isHoldingWords)
    }

    // MARK: Never beside anything else

    @Test func whateverBeginsEndsTheCardAndForgetsTheWords() async throws {
        let begins: [(String, @Sendable (World) async -> Void)] = [
            ("microphone off", { await $0.session.send(.micOff(true)) }),
            ("call", { $0.hearing.change { ($0.pause, $0.isInCall) = (.call, true) } }),
            ("heard in a call", { $0.hearing.change { $0.isInCall = true } }),
            ("dictation", { $0.hearing.change { $0.pause = .dictation } }),
            ("sleep", { $0.hearing.change { $0.pause = .asleep } }),
            ("stop", { await $0.session.send(.stop) }),
            ("new conversation", { await $0.session.send(.startOver) }),
            ("request", { _ = await $0.startTask() }),
        ]
        for (name, begin) in begins {
            let (world, card) = await world(after: call)
            let id = try #require(card).id
            await begin(world)
            await world.shows(name) { $0.speechNotice == nil }
            #expect(await !world.session.feedback.isHoldingWords, "\(name)")
            let runs = world.pilot.runs.count
            await world.session.send(.claimSpeech(id))
            await world.settle()
            #expect(world.pilot.runs.count == runs, "\(name)")
        }
    }

    @Test func aClaimNeverAnswersAConfirmationOrQuestion() async throws {
        for isQuestion in [true, false] {
            let (world, card) = await world(after: call)
            let id = try #require(card).id
            let run = await world.startTask()
            let question = isQuestion ? Task { await world.contact.ask("Which Anna?") } : nil
            let confirmation = isQuestion ? nil : await world.startConfirmation()
            await world.shows { $0.question != nil || $0.confirmation != nil }
            world.decider.answer(.ignore)
            await say(call, in: world)
            #expect(world.now.speechNotice == nil)
            await world.session.send(.claimSpeech(id))
            await world.settle()
            #expect(world.now.question != nil || world.now.confirmation != nil)
            #expect(world.pilot.runs.count == 1 && !run.isCancelled)
            await world.session.send(.stop)
            #expect(await question?.value == nil)
            if let confirmation { #expect(await confirmation.reply.value == false) }
        }
    }

    @Test func aClaimNeverEndsAPause() async throws {
        let (world, card) = await world(after: call)
        let run = await world.startTask()
        run.send(.paused)
        await world.shows(.paused)
        await world.session.send(.claimSpeech(try #require(card).id))
        await world.settle()
        #expect(world.now.pauses == [.takeover])
        #expect(world.pilot.resumes == 0 && world.pilot.runs.count == 1)
    }

    @Test func listeningGoesOnBesideTheCard() async {
        let (world, card) = await world(after: call)
        await say("how was school", in: world)
        #expect(world.now.speechNotice == card)
        #expect(world.hearing.isListening)
        world.decider.answer(.mainModel)
        await world.say("write a mail to Anna", began: world.clock.now, voice: .confirmed)
        #expect(await world.run(1).trust == .trusted)
        #expect(world.now.speechNotice == nil)
    }

    // MARK: Nobody can judge

    @Test func aMissingKeyIsSaidOnce() async throws {
        let (world, _) = await world()
        world.decider.answer { .undecided($0.origin, gap: .noKey) }
        await say("dinner is ready", .rejected, in: world)
        #expect(world.now.speechNotice == nil)
        await say("open the mail", in: world)
        let card = try #require(world.now.speechNotice)
        #expect(card.kind == .noKey)
        #expect(await !world.session.feedback.isHoldingWords)
        await world.session.send(.claimSpeech(card.id))
        #expect(world.now.speechNotice == card, "there is nothing to claim")
        await world.session.send(.closeSpeechNotice(card.id))
        await say("open the mail", in: world)
        #expect(world.now.speechNotice == nil)
        #expect(world.pilot.runs.isEmpty)
    }

    @Test func aCardWithoutWordsWaitsWhileSomethingElseGoesOn() async {
        let (world, _) = await world()
        world.decider.answer { .undecided($0.origin, gap: .noKey) }
        await say("open the mail", in: world)
        world.hearing.change { $0.pause = .dictation }
        await world.shows { $0.speechNotice == nil }
        world.hearing.change { $0.pause = nil }
        await world.shows { $0.speechNotice?.kind == .noKey }
        // It works again.
        world.decider.answer(.ignore)
        await say("how was school", in: world)
        #expect(world.now.speechNotice == nil)
    }

    @Test func anAnswerThatNeverComesCountsAsUnreachable() async {
        let (world, _) = await world()
        world.decider.answer { request in
            try? await Task.sleep(for: .seconds(600))
            return .undecided(request.origin)
        }
        for _ in 0..<2 {
            #expect(world.now.speechNotice == nil)
            await say("open the mail", in: world)
            await world.clock.finish(world.rules.decisionLimit)
            await world.settle()
        }
        await world.shows { $0.speechNotice?.kind == .unreachable }
        await world.clock.finish(world.rules.unreachableIsShown)
        await world.shows { $0.speechNotice == nil }
    }

    // MARK: The voice

    @Test func teachingTheVoiceIsOfferedAfterTheRequest() async {
        let (world, _) = await world()
        world.hearing.change { ($0.voiceID, $0.isVoiceprintOld) = (.enrolled, true) }
        world.decider.answer(.act(openNotes))
        for length in [0.4, 2, 2, 2] {
            #expect(world.now.speechNotice == nil)
            await say("open Notes", .tooShort, lasting: .seconds(length), in: world)
            await world.shows { $0.outcome == .done }
        }
        await world.shows { $0.speechNotice?.kind == .teachVoice }
    }

    /// Somebody else on this microphone, or the user on another one.
    @Test(arguments: [VoiceIDState.enrolled, .enrolledElsewhere])
    func aRejectedVoiceCountsOnlyWithAnotherMicrophone(state: VoiceIDState) async {
        let (world, _) = await world()
        world.hearing.change { ($0.voiceID, $0.isVoiceprintOld) = (state, true) }
        world.decider.answer(.act(openNotes))
        for _ in 0..<3 {
            await say("open Notes", .rejected, in: world)
            await world.shows { $0.outcome == .done }
        }
        await world.settle()
        #expect(world.now.speechNotice?.kind == (state == .enrolledElsewhere ? .teachVoice : nil))
    }

    @Test(arguments: [
        (VoiceMatch.tooShort, 0.4, VoiceDoubt.tooShort), (.tooShort, 2, .unknown), (.rejected, 0.7, .unknown),
    ])
    func anIgnoredYesOrAnswerSaysWhy(voice: VoiceMatch, length: Double, doubt: VoiceDoubt) async {
        let world = await World()
        _ = await world.startTask()
        func say(_ text: String) async {
            world.clock.advance(.seconds(5))
            let now = world.clock.now
            world.hearing.send(.speechStarted)
            world.hearing.send(
                .utterance(
                    Utterance(text: text, isFinal: true, began: now - .seconds(length), ended: now, voice: voice)))
            await world.heardEverything()
        }
        let (id, reply) = await world.startConfirmation()
        await say("yes")
        #expect(world.now.wasYesIgnored && world.now.voiceDoubt == doubt)
        // This one did not count for another reason.
        await world.type("yes")
        #expect(world.now.wasYesIgnored && world.now.voiceDoubt == nil)
        await world.session.send(.confirm(id, false))
        #expect(await reply.value == false)

        let answer = Task { await world.contact.ask("Which Anna?") }
        await world.shows { $0.question != nil && $0.voiceDoubt == nil }
        world.decider.answer { .undecided($0.origin, gap: .noKey) }
        await say("Anna Berg")
        await world.shows { $0.wasAnswerIgnored && $0.voiceDoubt == doubt }
        await world.session.send(.stop)
        #expect(await answer.value == nil)
    }
}
