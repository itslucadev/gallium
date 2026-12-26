import Core
import Decider
import Foundation
import Hearing
import Pilot
import Session
import Testing

@testable import SessionLive

private let openSafari = ToolCall.openApp("com.apple.Safari")
private let safari = ScreenView(frontApp: "com.apple.Safari", windowTitle: "Start")
private let wikipedia = ToolCall.openURL(URL(string: "https://www.wikipedia.org")!)

/// Somebody who speaks one sentence, piece by piece.
private struct Speaker {
    let world: World
    let id = UUID()

    func begins() { world.hearing.send(.speechStarted) }
    func says(
        _ text: String, isPause: Bool = false, isFinal: Bool = false, voice: VoiceMatch = .notChecked
    ) async {
        world.hearing.send(
            .utterance(
                Utterance(
                    id: id, text: text, language: english, isFinal: isFinal, isPause: isPause, voice: voice)))
        await world.heardEverything()
    }
    func pauses(_ text: String, voice: VoiceMatch = .notChecked) async {
        await says(text, isPause: true, voice: voice)
    }
    func ends(_ text: String, voice: VoiceMatch = .notChecked) async { await says(text, isFinal: true, voice: voice) }
}

private func world(_ route: @escaping @Sendable (String) -> Decision.Route) async -> (World, Speaker) {
    let world = await World()
    world.pilot.onCall { ToolResult(.done, screen: $0 == openSafari ? safari : mail) }
    world.decider.answer { Decision(route($0.text), source: .model) }
    // As the real one does with "Open Safari" and "go to Wikipedia".
    world.decider.findFirstStep { text in
        let words = text.split(separator: " ").map(String.init)
        for (start, call) in [("open Safari", openSafari), ("and go to Wikipedia", wikipedia)] {
            let count = start.split(separator: " ").count
            guard SpokenWords.isSame(words.prefix(count).joined(separator: " "), start) else { continue }
            return FirstStep(call, text: start, words: count, end: words.count > count ? .certain : .likely)
        }
        return nil
    }
    let speaker = Speaker(world: world)
    speaker.begins()
    return (world, speaker)
}

/// "Open Safari" is done while the user still speaks.
@Suite struct FirstStepTests {
    private static let routes: @Sendable (String) -> Decision.Route = {
        switch SpokenWords.normalized($0) {
        case "open safari": .act(openSafari)
        case "and go to wikipedia": .act(wikipedia)
        case "open safari not": .ignore
        default: .mainModel
        }
    }

    @Test func aHarmlessStepDoesNotWaitForTheEnd() async {
        let (world, speaker) = await world(Self.routes)
        await speaker.says("open Safari and")
        await until("opened") { world.pilot.actions.map(\.call) == [openSafari] }
        #expect(world.now.entries.isEmpty)
        await speaker.ends("open Safari and look for flights")
        let run = await world.run(1)
        #expect(run.lastMessage.contains("open_app") && run.lastMessage.contains("Do not do that again"))
        #expect(world.pilot.actions.count == 1)
    }

    @Test func aWordThatMayBeCutOffHasToStay() async {
        let (world, speaker) = await world(Self.routes)
        await speaker.says("open Safari")
        await world.settle()
        #expect(world.pilot.actions.isEmpty)
        await speaker.says("open Safari")
        await until("opened") { world.pilot.actions.count == 1 }
    }

    @Test func whatIsDoneAlreadyIsNotDoneAgain() async {
        let (world, speaker) = await world(Self.routes)
        await speaker.says("open Safari and")
        await until("opened") { world.pilot.actions.count == 1 }
        await speaker.pauses("open Safari and go to Wikipedia")
        await until("both done") { world.pilot.actions.map(\.call) == [openSafari, wikipedia] }
        await speaker.ends("open Safari and go to Wikipedia, please.")
        await world.shows(.done)
        #expect(world.pilot.actions.count == 2)
        #expect(world.pilot.runs.isEmpty)
        #expect(world.lines == ["open Safari and go to Wikipedia, please."])
    }

    @Test func aSentenceThatEndsDuringTheStepWaitsForIt() async {
        let (world, speaker) = await world(Self.routes)
        let gate = AsyncStream<Void>.makeStream()
        world.pilot.onCall { call in
            if call == openSafari { for await _ in gate.stream { break } }
            return ToolResult(.done, screen: safari)
        }
        await speaker.says("open Safari and")
        await until("begun") { world.pilot.actions.count == 1 }
        await speaker.ends("open Safari")
        await world.settle()
        #expect(world.pilot.actions.count == 1)
        gate.continuation.yield()
        await world.shows(.done)
        #expect(world.pilot.actions.count == 1)
    }

    @Test func whoTakesItBackGetsTheirAppBack() async {
        let (world, speaker) = await world(Self.routes)
        await speaker.pauses("open Safari")
        await until("opened") { world.pilot.actions.count == 1 }
        await speaker.ends("open Safari not")
        await until("went back") { world.pilot.actions.map(\.call) == [openSafari, .openApp("com.apple.mail")] }
        await world.settle()
        #expect(world.now.entries.isEmpty)
        #expect(world.now.state == .idle)
    }

    @Test func aWebsiteNobodyWantedGoesToTheBackToo() async {
        let (world, speaker) = await world(Self.routes)
        world.pilot.onCall { ToolResult(.done, screen: $0 == wikipedia ? safari : mail) }
        await speaker.pauses("and go to Wikipedia")
        await until("opened") { world.pilot.actions.count == 1 }
        world.hearing.send(.speechDiscarded)
        await until("went back") { world.pilot.actions.map(\.call) == [wikipedia, .openApp("com.apple.mail")] }
    }

    @Test func aStepOnItsWayIsUndoneWhenItIsThere() async {
        let (world, speaker) = await world(Self.routes)
        let gate = AsyncStream<Void>.makeStream()
        world.pilot.onCall { call in
            // Not to be cancelled, like an app that is opening already.
            if call == openSafari { await Task { for await _ in gate.stream { break } }.value }
            return ToolResult(.done, screen: call == openSafari ? safari : mail)
        }
        await speaker.says("open Safari and")
        await until("begun") { world.pilot.actions.count == 1 }
        world.hearing.send(.speechDiscarded)
        await world.settle()
        #expect(world.pilot.actions.count == 1)
        gate.continuation.yield()
        await until("went back") { world.pilot.actions.map(\.call) == [openSafari, .openApp("com.apple.mail")] }
    }

    /// The older sentence would replace the newer request.
    @Test func nothingGoesAheadWhileAnOlderSentenceIsJudged() async {
        let (world, speaker) = await world { _ in .mainModel }
        let gate = AsyncStream<Void>.makeStream()
        world.decider.answer { request in
            if request.text == "Write to Anna" { for await _ in gate.stream { break } }
            return Decision(.mainModel, source: .model)
        }
        await speaker.ends("Write to Anna")
        let next = Speaker(world: world)
        next.begins()
        await next.pauses("Write to Tom")
        await world.settle()
        #expect(world.pilot.runs.isEmpty)
        gate.continuation.yield()
        let old = await world.run(1)
        #expect(old.lastMessage.hasSuffix("Write to Anna"))
        await next.ends("Write to Tom")
        let new = await world.run(2)
        #expect(new.lastMessage.hasSuffix("Write to Tom") && old.isCancelled && !new.isCancelled)
    }

    @Test(arguments: [Decision.Route.ignore, .chat, .mainModel, .askFirst(openSafari)])
    func onlyWhatIsMeantAndHarmlessIsDoneEarly(route: Decision.Route) async {
        let (world, speaker) = await world { _ in route }
        await speaker.says("open Safari and")
        await world.settle()
        await speaker.says("open Safari and more")
        await world.settle()
        #expect(world.pilot.actions.isEmpty)
    }

    @Test func withoutAJudgementNothingIsDoneEarly() async {
        let (world, speaker) = await world(Self.routes)
        world.decider.answer { _ in Decision(.act(openSafari), source: .phrases, gap: .unreachable) }
        await speaker.says("open Safari and")
        await world.settle()
        #expect(world.pilot.actions.isEmpty)
    }

    @Test func aRunningTaskIsReplacedByCompleteSentencesOnly() async {
        let (world, speaker) = await world(Self.routes)
        world.hearing.send(.speechDiscarded)
        await world.heardEverything()
        let run = await world.startTask()
        let before = world.pilot.actions.count
        speaker.begins()
        await speaker.says("open Safari and")
        await speaker.pauses("open Safari and go to Wikipedia")
        await world.settle()
        #expect(world.pilot.actions.count == before)
        #expect(!run.isCancelled)
    }
}

/// In a pause the request begins, but nobody notices before the sentence is over.
@Suite struct TrialTests {
    private let archiving = ToolCall.click(.element("e1"), .single)

    @Test func thinkingBeginsInThePauseAndGoesOnAtTheEnd() async {
        let (world, speaker) = await world { _ in .chat }
        await speaker.pauses("What do you see?")
        let run = await world.run(1)
        run.send(.text("A mail."))
        await world.settle()
        #expect(world.now.entries.isEmpty, "nothing is said before the end")
        await speaker.ends("What do you see?")
        await world.shows { $0.entries.map(\.text) == ["What do you see?", "A mail."] }
        #expect(world.pilot.runs.count == 1)
        #expect(world.decider.requests.count == 1)
    }

    @Test func aClickWaitsForTheEnd() async {
        let (world, speaker) = await world { [archiving] _ in .act(archiving) }
        await speaker.pauses("Click archive")
        await world.shows(.working)
        await world.settle()
        #expect(world.pilot.actions.isEmpty)
        await speaker.ends("Click archive")
        await world.shows(.done)
        #expect(world.pilot.actions.map(\.call) == [archiving])
        #expect(world.decider.requests.count == 1)
    }

    @Test func whoGoesOnTakesTheRequestBack() async {
        let (world, speaker) = await world { [archiving] in $0 == "Click archive" ? .act(archiving) : .mainModel }
        await speaker.pauses("Click archive")
        await world.shows(.working)
        await speaker.says("Click archive no")
        await world.shows(.listening)
        await speaker.ends("Click archive no reload")
        let run = await world.run(1)
        #expect(world.pilot.actions.isEmpty)
        #expect(world.lines == ["Click archive no reload"])
        #expect(!run.lastMessage.contains("interrupted"), "the main model never hears of it")
    }

    @Test func aRequestTakenBackEndsTheMainModelAndGetsItReadyAgain() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna")
        let first = await world.run(1)
        let prepared = world.pilot.prepared.count
        await speaker.ends("Write to Anna, no wait")
        await until("cancelled") { first.isCancelled }
        await until("ready again") { world.pilot.prepared.count > prepared }
        let second = await world.run(2)
        #expect(second.turn.conversation != first.turn.conversation, "nobody goes on with what was taken back")
        #expect(world.pilot.prepared.last == second.turn.conversation)
    }

    @Test func anotherVoiceAtTheEndIsAnotherRequest() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna", voice: .confirmed)
        #expect(await world.run(1).trust == .trusted)
        await speaker.ends("Write to Anna", voice: .rejected)
        #expect(await world.run(2).trust == .untrusted)
        #expect(world.pilot.runs[0].isCancelled)
    }

    @Test func stoppingInTheMiddleOfTheSentenceStopsAllOfIt() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna")
        let run = await world.run(1)
        await world.session.send(.stop)
        await until("cancelled") { run.isCancelled }
        await speaker.ends("Write to Anna")
        await world.settle()
        #expect(world.pilot.runs.count == 1)
        #expect(world.now.entries.isEmpty)
    }

    @Test func discardedSpeechLeavesNothing() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna")
        let run = await world.run(1)
        world.hearing.send(.speechDiscarded)
        await until("cancelled") { run.isCancelled }
        await world.shows(.idle)
        #expect(world.now.entries.isEmpty)
    }

    @Test func withoutAnEndTheRequestDoesNotHang() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna")
        let run = await world.run(1)
        await world.clock.finish(world.rules.trialLasts)
        await until("cancelled") { run.isCancelled }
    }

    @Test func aFailureShowsOnlyAfterTheEnd() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna")
        await world.run(1).finish(Problem.offline)
        await world.settle()
        #expect(world.now.problem == nil)
        await speaker.ends("Write to Anna")
        await world.shows { $0.problem == .offline }
    }

    @Test(arguments: ["stop", "yes", "again", "go on"]) func wordsThatNeedAContextWait(word: String) async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses(word)
        await world.settle()
        #expect(world.pilot.runs.isEmpty)
    }

    @Test func aTypedRequestDoesNotContinueTheOneOnTrial() async {
        let (world, speaker) = await world { _ in .mainModel }
        await speaker.pauses("Write to Anna")
        _ = await world.run(1)
        await world.type("open the calendar")
        let typed = await world.run(2)
        #expect(!typed.lastMessage.contains("Anna"))
    }
}
