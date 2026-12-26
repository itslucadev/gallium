import Core
import Decider
import Foundation
import Hearing
import Session
import Testing

@testable import SessionLive

/// Every voice may ask for something, but only the user is trusted: a known voice, the talk key or typing.
@Suite(.timeLimit(.minutes(1)))
struct TrustTests {
    /// What this voice says while nothing or something else is going on, and the run that comes of it.
    private func say(
        _ text: String, _ voice: VoiceMatch, in world: World, run number: Int
    ) async -> TestPilot.Run {
        world.decider.answer(.mainModel)
        await world.say(text, began: world.clock.now, voice: voice)
        return await world.run(number)
    }

    @Test func onlyAConfirmedOrUncheckedVoiceIsTrusted() async {
        let expected: [VoiceMatch: Trust] = [
            .notChecked: .trusted, .confirmed: .trusted, .rejected: .untrusted, .tooShort: .untrusted,
        ]
        for voice in VoiceMatch.allCases {
            let world = await World()
            #expect(await say("send the mail", voice, in: world, run: 1).trust == expected[voice], "\(voice)")
        }
    }

    @Test func aTypedRequestIsTrusted() async {
        #expect(await World().startTask().trust == .trusted)
    }

    /// Hearing does not check the voice while the key is held.
    @Test func aRequestWithTheTalkKeyIsTrusted() async {
        let world = await World()
        await world.session.send(.talk(true))
        let run = await say("send the mail", .notChecked, in: world, run: 1)
        #expect(world.decider.requests.map(\.origin) == [.hotkey])
        #expect(run.trust == .trusted)
    }

    @Test(arguments: [VoiceMatch.rejected, .tooShort, .confirmed])
    func aDirectActionCarriesTheTrust(voice: VoiceMatch) async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        await world.say("open Notes", began: world.clock.now, voice: voice)
        await world.shows { $0.outcome == .done }
        #expect(world.pilot.trusts == [voice == .confirmed ? .trusted : .untrusted])
    }

    // MARK: Chains

    @Test func aTrustedCorrectionDoesNotVouchForAnUntrustedRequest() async {
        let world = await World()
        let first = await say("send it to everyone", .rejected, in: world, run: 1)
        #expect(await say("only to Anna", .confirmed, in: world, run: 2).trust == .untrusted)
        #expect(first.isCancelled)
        await world.type("and make it short")
        #expect(await world.run(3).trust == .untrusted)
    }

    @Test func anUntrustedCorrectionMakesATrustedRequestUntrusted() async {
        let world = await World()
        _ = await world.startTask()
        #expect(await say("send it to everyone", .rejected, in: world, run: 2).trust == .untrusted)
        #expect(await say("only to Anna", .confirmed, in: world, run: 3).trust == .untrusted)
    }

    /// Once it is done, the old request says nothing about the next one.
    @Test func aNewRequestIsTrustedAgain() async {
        let world = await World()
        let first = await say("send it to everyone", .rejected, in: world, run: 1)
        first.send(.text("Sent."))
        first.finish(as: .reached)
        await world.shows { $0.outcome == .done }
        let second = await say("write a mail to Anna", .confirmed, in: world, run: 2)
        #expect(second.trust == .trusted)
        // The older words are still marked as those of somebody else.
        #expect(second.turn.messages.first?.trust == .untrusted)
    }

    /// The model still reads about the open request and may finish it, whatever words the user takes.
    @Test func anOpenUntrustedRequestIsNotFinishedWithTheTrustOfTheUser() async {
        let world = await World()
        _ = await say("send it to everyone", .rejected, in: world, run: 1)
        await world.session.send(.stop)
        await world.shows { $0.outcome == .stopped }
        // A direct action in between settles nothing, the model knows nothing of it.
        world.decider.answer(.act(openNotes))
        await world.say("open Notes", began: world.clock.now, voice: .confirmed)
        await world.shows { $0.outcome == .done }
        #expect(world.pilot.trusts.last == .trusted)

        let second = await say("now finish the mail", .confirmed, in: world, run: 2)
        #expect(second.trust == .untrusted)
        second.send(.text("Sent."))
        second.finish(as: .reached)
        await world.shows { $0.outcome == .done && $0.state != .working }
        #expect(await say("write a mail to Anna", .confirmed, in: world, run: 3).trust == .trusted)
    }

    /// The model may have asked back in its answer. A question that was only about looking leaves nothing open.
    @Test(arguments: [Decision.Route.mainModel, .chat])
    func anAnsweredUntrustedTaskStaysOpen(route: Decision.Route) async {
        let world = await World()
        world.decider.answer(route)
        await world.say("send it to everyone", began: world.clock.now, voice: .rejected)
        let first = await world.run(1)
        first.send(.text("Which mail?"))
        first.finish(as: .answered)
        await world.shows { $0.outcome == .answered }
        let second = await say("the one to Anna", .confirmed, in: world, run: 2)
        #expect(second.trust == (route == .chat ? .trusted : .untrusted))
    }

    @Test(arguments: ["go on", "weiter", "try again", "noch mal"])
    func continuingOrRepeatingKeepsTheTrust(words: String) async {
        let world = await World()
        _ = await say("send it to everyone", .rejected, in: world, run: 1)
        await world.session.send(.stop)
        await world.shows { $0.outcome == .stopped }
        #expect(await say(words, .confirmed, in: world, run: 2).trust == .untrusted)
    }

    @Test func aRetryKeepsTheTrust() async {
        let world = await World()
        // Trusted by itself, but it corrects a request that was not.
        _ = await say("send it to everyone", .tooShort, in: world, run: 1)
        await say("only to Anna", .confirmed, in: world, run: 2).finish(Problem.offline)
        await world.shows(.error)
        await world.session.send(.retry)
        #expect(await world.run(3).trust == .untrusted)
        await world.run(3).finish(Problem.offline)
        await world.shows(.error)
        await world.session.send(.retry)
        #expect(await world.run(4).trust == .untrusted)
    }

    @Test func aModelThatTakesOverADirectActionGetsTheTrust() async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        world.pilot.onCall { $0 == .look ? ToolResult(.done, screen: mail) : ToolResult(.failed) }
        await world.say("open Notes", began: world.clock.now, voice: .rejected)
        #expect(await world.run(1).trust == .untrusted)
    }

    /// Speech that was not meant for Gallium changes nothing about the running task.
    @Test func ignoredSpeechLeavesTheTrust() async {
        let world = await World()
        _ = await world.startTask()
        world.decider.answer(.ignore)
        await world.say("dinner is ready", began: world.clock.now, voice: .rejected)
        await until { world.decider.requests.count == 2 }
        await world.shows(.working)
        await world.type("and copy Tom")
        #expect(await world.run(2).trust == .trusted)
    }

    // MARK: The pause

    /// Another request would take the mouse from the user just like "go on".
    @Test(arguments: [VoiceMatch.rejected, .tooShort])
    func noRequestOfAnUnknownVoiceEndsAPause(voice: VoiceMatch) async {
        let world = await World()
        let run = await world.startTask()
        run.send(.paused)
        await world.shows(.paused)
        world.clock.advance(world.rules.reactionTime)
        for words in ["continue", "finish the mail now"] {
            await world.say(words, began: world.clock.now, voice: voice)
        }
        await world.settle()
        #expect(world.now.state == .paused)
        #expect(world.pilot.resumes == 0 && world.pilot.runs.count == 1)
        #expect(world.decider.requests.count == 1)
        _ = await say("finish the mail now", .confirmed, in: world, run: 2)
    }

    @Test func aPauseThatBeginsWhileSpeechIsJudgedHolds() async {
        let world = await World()
        let run = await world.startTask()
        let (gate, open) = AsyncStream<Void>.makeStream()
        world.decider.answer { _ in
            for await _ in gate { break }
            return Decision(.mainModel, source: .model)
        }
        await world.say("finish the mail now", began: world.clock.now, voice: .rejected)
        await until { world.decider.requests.count == 2 }
        run.send(.paused)
        await world.shows { $0.pauses == [.takeover] }
        open.yield()
        await world.shows { $0.heard == nil }
        await world.settle()
        #expect(!run.isCancelled && world.pilot.runs.count == 1)
    }

    // MARK: Privacy

    @Test func wordsThatWereNotMeantForGalliumAreForgotten() async {
        let world = await World()
        world.decider.answer(.ignore)
        await world.say("my doctor called", began: world.clock.now, voice: .rejected)
        await until { world.decider.requests.count == 1 }
        await world.shows { $0.state == .idle && $0.heard == nil }
        #expect(world.lines.isEmpty)
        let run = await world.startTask()
        #expect(!run.turn.messages.map(text).joined().contains("doctor"))
        #expect(world.decider.requests.last?.lastAnswer == nil)
        #expect(world.decider.requests.last?.text == "write a mail to Anna")
        await until { await !world.session.remembers("doctor") }
    }
}

/// `until` for conditions that ask an actor.
private func until(_ isTrue: () async -> Bool) async {
    for _ in 0..<2_000 {
        if await isTrue() { return }
        await Task.yield()
    }
    Issue.record("never happened")
}

extension LiveSession {
    fileprivate func remembers(_ word: String) -> Bool {
        let texts =
            conversation.exchanges.map(\.request) + entries.map(\.text)
            + [heard, lastAnswer?.text, failed?.request.text].compactMap(\.self)
        return texts.contains { $0.contains(word) } || ears.speech != nil
    }
}
