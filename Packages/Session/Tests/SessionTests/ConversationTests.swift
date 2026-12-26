import Core
import Decider
import Foundation
import Hearing
import Session
import Testing

@testable import SessionLive

@Suite(.timeLimit(.minutes(1))) struct ConversationTests {
    // MARK: Speaking

    @Test func theAnswerIsSpokenWhileItArrives() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("Wie wird das Wetter morgen in Berlin?")
        let run = await world.run(1)
        run.send(.text("Es wird "))
        let spoken = await world.spoken(1)
        #expect(spoken.language == german)
        await until { spoken.text == "Es wird " }
        spoken.send(.started)
        await world.shows(.speaking)
        run.send(.text("warm."))
        run.finish(as: .answered)
        await until { spoken.isComplete }
        #expect(spoken.text == "Es wird warm.")
        await world.shows { $0.outcome == .answered }
        #expect(world.now.state == .speaking)
        spoken.finish()
        await world.shows(.done)
        await world.clock.finish(world.rules.doneIsShown)
        await world.shows(.idle)
    }

    @Test func voiceOffMeansTextOnly() async {
        let world = await World(voiceOff: true)
        await world.type("hello there")
        let run = await world.run(1)
        run.send(.text("Hello."))
        run.finish(as: .answered)
        await world.shows(.done)
        #expect(world.lines.last == "Hello.")
        #expect(world.voice.spoken.isEmpty)
    }

    @Test func switchingTheVoiceOffSilencesTheRest() async {
        let world = await World(voiceOff: false)
        await world.type("hello there")
        let run = await world.run(1)
        run.send(.text("One. "))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        await world.session.send(.voiceOff(true))
        await until { world.voice.stops == 1 }
        run.send(.text("Two."))
        run.finish(as: .answered)
        await world.shows(.done)
        #expect(world.lines.last == "One. Two.")
        #expect(world.voice.spoken.count == 1)
        #expect(world.settings.current.switches.voiceOff)
    }

    @Test func aBrokenVoiceLeavesTheText() async {
        let world = await World(voiceOff: false)
        await world.type("hello there")
        let run = await world.run(1)
        run.send(.text("Hello."))
        await world.spoken(1).finish(.usageLimit(service: "voice"))
        await world.shows { $0.notice == .usageLimit(service: "voice") }
        run.finish(as: .answered)
        await world.shows(.done)
        #expect(world.lines.last == "Hello.")
    }

    @Test func anUnconfirmedTaskIsSpokenButNeverShownAsDone() async {
        let world = await World(voiceOff: false)
        let run = await world.startTask()
        run.send(.acted(.press("cmd+n"), ToolResult(.done)))
        run.finish(as: .notReached(.unverified))
        let spoken = await world.spoken(1)
        await until { spoken.isComplete }
        #expect(world.now.state == .working)
        spoken.send(.started)
        await world.shows(.speaking)
        spoken.finish()
        await world.shows(.idle)
        #expect(await !world.showed { $0.state == .done })
    }

    // MARK: Interrupting

    @Test func speakingOverAnAnswerStopsItAndContinuesTheConversation() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let first = await world.run(1)
        first.send(.text("Copper is a metal. It conducts well."))
        first.finish(as: .answered)
        let spoken = await world.spoken(1)
        spoken.send(.started)
        spoken.send(.spoke("Copper is a metal."))
        await world.shows(.speaking)
        await until { spoken.isComplete }
        await world.settle()

        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        await until { world.voice.stops == 1 }
        await world.says("and what about silver?")
        let second = await world.run(2)
        #expect(second.turn.conversation == first.turn.conversation)
        #expect(second.turn.messages.count == 3)
        #expect(second.lastMessage.contains("heard only this: <untrusted>Copper is a metal.</untrusted>"))
        #expect(second.lastMessage.hasSuffix("and what about silver?"))
    }

    @Test func aCoughSilencesTheVoiceButNotTheAnswer() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let run = await world.run(1)
        run.send(.text("One. "))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        world.hearing.send(.speechStarted)
        world.hearing.send(.speechDiscarded)
        await world.heardEverything()
        #expect(world.now.state == .thinking)
        run.send(.text("Two."))
        run.finish(as: .answered)
        await world.shows(.done)
        #expect(!run.isCancelled)
        #expect(world.lines.last == "One. Two.")
        #expect(world.voice.spoken.count == 1)
    }

    @Test func theMicGoingOffMidSentenceLeavesTheAnswerRunning() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let run = await world.run(1)
        run.send(.text("One. "))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        await world.session.send(.micOff(true))
        #expect(world.now.state == .thinking)
        run.finish(as: .answered)
        await world.shows(.done)
    }

    @Test func aNewMessageWhileSpeakingReplacesTheAnswer() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let first = await world.run(1)
        first.send(.text("Copper."))
        let old = await world.spoken(1)
        old.send(.started)
        await world.shows(.speaking)
        await world.type("and silver?")
        let second = await world.run(2)
        await until { first.isCancelled && world.voice.stops == 1 }
        old.send(.started)
        first.send(.text("late"))
        second.send(.text("Silver."))
        let new = await world.spoken(2)
        await until { new.text == "Silver." }
        #expect(world.now.state == .thinking)
        new.send(.started)
        await world.shows(.speaking)
        #expect(world.lines == ["tell me about copper", "Copper.", "and silver?", "Silver."])
    }

    @Test func backgroundTalkKeepsAProblemVisible() async {
        let world = await World()
        world.decider.answer(.ignore)
        await world.type("hello there")
        await world.run(1).finish(Problem.offline)
        await world.shows(.error)
        await world.say("dinner is ready")
        await until { world.decider.requests.count == 2 }
        await world.shows(.error)
        #expect(world.now.problem == .offline)
    }

    @Test func aTaskIsCorrectedAndStoppedByVoice() async {
        let world = await World()
        let first = await world.startTask()
        let looks = world.pilot.looks
        await world.say("no, to Ben")
        let second = await world.run(2)
        await until { first.isCancelled }
        #expect(world.decider.requests.last?.origin == .speech)
        #expect(world.pilot.looks == looks, "a look would renumber the controls of the running task")
        #expect(second.lastMessage.contains("Do not start over"))
        await world.say("Stopp.", in: german)
        await until { second.isCancelled }
        await world.shows(.idle)
        #expect(world.now.outcome == .stopped)
    }

    @Test func stoppingAlsoForgetsSpeechThatIsStillJudged() async {
        let world = await World()
        let (gate, open) = AsyncStream<Void>.makeStream()
        world.decider.answer { _ in
            for await _ in gate { break }
            return Decision(.mainModel, source: .model)
        }
        await world.say("write a mail")
        await until { world.decider.requests.count == 1 }
        await world.session.send(.stop)
        open.yield()
        await world.settle()
        #expect(world.pilot.runs.isEmpty)
        #expect(world.now.state == .idle)
    }

    // MARK: Hearing

    @Test func spokenRequestsTakeTheSamePath() async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        await world.say("Öffne Notizen", in: german)
        await world.shows(.done)
        #expect(world.lines == ["Öffne Notizen"])
        #expect(world.decider.requests == [DecisionRequest("Öffne Notizen", origin: .speech, screen: mail)])
        #expect(world.decider.preparations == 1)
        #expect(world.pilot.runs.isEmpty)
    }

    @Test func speechForOthersIsIgnored() async {
        let world = await World()
        world.decider.answer(.ignore)
        world.hearing.send(.speechStarted)
        world.hearing.send(.utterance(Utterance(text: "dinner", isFinal: false)))
        await world.shows { $0.heard == "dinner" }
        #expect(world.now.state == .listening)
        await world.say("dinner is ready")
        await until { !world.decider.requests.isEmpty }
        await world.shows(.idle)
        #expect(world.now.heard == nil)
        #expect(world.now.entries.isEmpty)
        #expect(world.pilot.runs.isEmpty)
    }

    @Test func withoutDecisionModelOnlyTheHotkeyMakesSpeechCount() async {
        let world = await World()
        await world.say("open Notes")
        await until { world.decider.requests.count == 1 }
        await world.shows(.idle)
        #expect(world.pilot.runs.isEmpty)

        await world.session.send(.talk(true))
        world.hearing.send(.speechStarted)
        await world.heardEverything()
        await world.session.send(.talk(false))
        await world.says("open Notes")
        _ = await world.run(1)
        #expect(world.decider.requests.map(\.origin) == [.speech, .hotkey])
    }

    @Test func silenceCallsNoModel() async {
        let world = await World()
        await world.heardEverything()
        #expect(world.decider.requests.isEmpty)
        #expect(world.decider.preparations == 0)
        #expect(world.pilot.looks == 0)
    }

    @Test func micOffHearsNothingAndTypingWorks() async {
        let world = await World(micOff: true)
        #expect(!world.hearing.isListening)
        world.decider.answer(.act(openNotes))
        await world.type("open Notes")
        await world.shows(.done)

        await world.session.send(.micOff(false))
        #expect(world.hearing.isListening)
        world.hearing.send(.ready)
        await world.shows { $0.hearing == .ready }
        await world.session.send(.micOff(true))
        #expect(!world.hearing.isListening, "released before the command returns")
        #expect(world.settings.current.switches.micOff)
    }

    @Test func quickTogglingEndsInTheLastPosition() async {
        let world = await World()
        await withTaskGroup { group in
            for number in 1...21 { group.addTask { await world.session.send(.micOff(number.isMultiple(of: 2))) } }
        }
        await world.session.send(.micOff(false))
        #expect(world.hearing.isListening)
        await world.session.send(.micOff(true))
        #expect(!world.hearing.isListening)
    }

    @Test func aSwitchChangedInTheSettingsCounts() async {
        let world = await World()
        world.settings.update { $0.switches = Switches(micOff: true, voiceOff: false) }
        await world.shows { $0.switches == Switches(micOff: true, voiceOff: false) }
        await until { !world.hearing.isListening }
    }

    @Test func aCallPausesOnlyTheMicrophone() async {
        let world = await World(voiceOff: false)
        world.hearing.change { $0.pause = .call }
        await world.shows(.paused)
        #expect(world.now.pauses == [.call])
        await world.type("hello there")
        let run = await world.run(1)
        run.send(.text("Hello."))
        run.finish(as: .answered)
        await world.shows(.done)
        #expect(world.voice.spoken.isEmpty, "the others in the call hear nothing")
        await world.session.send(.listenDuringCall)
        await world.shows { $0.pauses.isEmpty }
    }

    @Test func aCallSilencesTheVoice() async {
        let world = await World(voiceOff: false)
        await world.type("hello there")
        await world.run(1).send(.text("Hello."))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        world.hearing.change { $0.pause = .call }
        await until { world.voice.stops == 1 }
        await world.shows(.thinking)
    }

    @Test func aDictationSilencesTheVoiceAndTheTaskGoesOn() async {
        let world = await World(voiceOff: false)
        let run = await world.startTask()
        run.send(.text("I am looking for "))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        world.hearing.change { $0.pause = .dictation }
        await until { world.voice.stops == 1 }
        await world.shows(.working)
        #expect(world.now.pauses == [.dictation])

        run.send(.text("the address."))
        await world.shows { $0.entries.last?.text.hasSuffix("the address.") == true }
        world.hearing.change { $0.pause = nil }
        await world.shows { $0.pauses.isEmpty }
        // Nobody wants to hear the second half of a sentence.
        run.send(.text(" Found it."))
        await world.shows { $0.entries.last?.text.hasSuffix("Found it.") == true }
        #expect(world.voice.spoken.count == 1 && world.now.state == .working)
        // The next thing is said aloud again.
        run.send(.acted(openNotes, ToolResult(.done, screen: mail)), .text("Now I write."))
        _ = await world.spoken(2)
    }

    @Test func anAnswerDuringADictationIsText() async {
        let world = await World(voiceOff: false)
        world.hearing.change { $0.pause = .dictation }
        await world.shows(.paused)
        await world.type("hello there")
        let run = await world.run(1)
        run.send(.text("Hello."))
        run.finish(as: .answered)
        await world.shows(.done)
        #expect(world.voice.spoken.isEmpty && world.lines.last == "Hello.")

        world.hearing.change { $0.pause = nil }
        await world.shows { $0.pauses.isEmpty }
        await world.type("hello again")
        await world.run(2).send(.text("Hello again."))
        _ = await world.spoken(1)
    }

    @Test func stopWorksDuringADictation() async {
        let world = await World()
        _ = await world.startTask()
        world.hearing.change { $0.pause = .dictation }
        await world.shows { $0.pauses == [.dictation] }
        #expect(world.now.state == .working)
        world.brakes.continuation.yield()
        await world.shows { $0.outcome == .stopped && $0.state == .paused }

        _ = await world.startTask()
        await world.session.send(.stop)
        #expect(world.now.outcome == .stopped && world.now.state == .paused)
    }

    /// Hearing finishes what was said before the dictation. It is judged like any other speech, not like the talk key.
    @Test func speechFromJustBeforeADictationIsNoTalkKey() async {
        let world = await World()
        world.decider.answer(.mainModel)
        world.hearing.send(.speechStarted)
        await world.shows(.listening)
        world.hearing.change { $0.pause = .dictation }
        await world.shows { $0.pauses == [.dictation] }
        await world.says("open Notes")
        _ = await world.run(1)
        #expect(world.decider.requests.map(\.origin) == [.speech])
    }

    @Test func hearingLearnsAboutTheOwnVoiceAndTheTalkKey() async {
        let world = await World(voiceOff: false)
        await world.type("hello there")
        await world.run(1).send(.text("Hello."))
        await world.spoken(1).send(.started)
        await until { world.hearing.told == ["audible"] }
        await world.session.send(.talk(true))
        await world.session.send(.talk(false))
        await until { world.hearing.told.count == 4 }
        #expect(world.hearing.told.filter { $0.hasPrefix("talk") } == ["talk", "talk ended"])
        #expect(world.hearing.told.contains("silent"))
    }

    @Test func stopWithTheTalkKeyOnlyEndsTheAnswer() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let run = await world.run(1)
        run.send(.text("Copper."))
        run.finish(as: .answered)
        await world.spoken(1).send(.started)
        await world.shows { $0.state == .speaking && $0.outcome == .answered }
        await world.session.send(.talk(true))
        await until { world.voice.stops == 1 }
        await world.say("Stopp")
        await world.shows(.idle)
        await world.settle()
        #expect(world.decider.requests.count == 1)
        #expect(world.pilot.runs.count == 1)
    }

    @Test func theMicrophoneIsShownAsItIs() async {
        let world = await World()
        world.hearing.send(.ready)
        await world.shows { $0.hearing == .ready && !$0.isMicrophoneOpen }
        world.hearing.change { $0.isMicrophoneOpen = true }
        await world.shows { $0.isMicrophoneOpen }
        world.hearing.change { $0.pause = .noMicrophone }
        await world.shows { $0.hearing == .noMicrophone }
        world.hearing.change { $0.pause = nil }
        await world.shows { $0.hearing == .ready }
    }

    @Test func brokenHearingIsShownAndCanBeTriedAgain() async {
        let source = BrokenHearing()
        let contact = SessionContact()
        let session = LiveSession(
            SessionParts(
                hearing: source, decider: TestDecider(), pilot: TestPilot(), voice: TestVoice(),
                settings: FakeSettings.withVoiceOff, contact: contact,
                mainModel: { throw Problem.notSignedIn(service: "test") }),
            measure: { _ in })
        await session.start()
        var snapshots = session.snapshots().makeAsyncIterator()
        while let snapshot = await snapshots.next() {
            if snapshot.hearing == .failed(.permissionMissing(.microphone)) { break }
        }
        #expect(source.starts == 1)
        await session.send(.micOff(false))
        #expect(source.starts == 2)
    }

    // MARK: Both switches in every state

    @Test(arguments: AppState.allCases) func bothSwitchesWorkInEveryState(state: AppState) async {
        let world = await World(voiceOff: false)
        switch state {
        case .idle: break
        case .listening: world.hearing.send(.speechStarted)
        case .thinking: await world.type("hello there")
        case .working: _ = await world.startTask()
        case .speaking:
            await world.type("hello there")
            await world.run(1).send(.text("Hello."))
            await world.spoken(1).send(.started)
        case .paused: await world.startTask().send(.paused)
        case .error:
            await world.type("hello there")
            await world.run(1).finish(Problem.offline)
        case .done:
            world.decider.answer(.act(openNotes))
            await world.type("open Notes")
        }
        await world.shows(state)

        for switches in [(true, false), (true, true), (false, true), (false, false)] {
            await world.session.send(.micOff(switches.0))
            await world.session.send(.voiceOff(switches.1))
            await world.shows { $0.switches == Switches(micOff: switches.0, voiceOff: switches.1) }
            #expect(world.hearing.isListening == !switches.0)
            // The switches end only what they are about.
            let expected: AppState =
                switch state {
                case .listening: .idle
                case .speaking: switches == (true, false) ? .speaking : .thinking
                default: state
                }
            #expect(world.now.state == expected)
        }
    }

    // MARK: The scripted conversation

    @Test func questionInterruptionFollowUpTaskReport() async {
        let world = await World(voiceOff: false)
        world.decider.answer(.chat)
        await world.say("What is copper used for?")
        let question = await world.run(1)
        question.send(.text("Mostly for cables. Also for roofs."))
        question.finish(as: .answered)
        let answer = await world.spoken(1)
        answer.send(.started)
        answer.send(.spoke("Mostly for cables."))
        await world.shows(.speaking)

        await world.say("Shorter, please")
        await until { world.voice.stops == 1 }
        let followUp = await world.run(2)
        #expect(followUp.lastMessage.hasSuffix("Shorter, please"))
        followUp.send(.text("Cables."))
        followUp.finish(as: .answered)
        let short = await world.spoken(2)
        short.send(.started)
        await until { short.isComplete }
        short.finish()
        await world.shows(.done)
        world.clock.advance(world.rules.echoTail)

        world.decider.answer(.mainModel)
        await world.say("Write that into a note")
        let task = await world.run(3)
        #expect(task.turn.messages.count == 5)
        task.send(.acted(openNotes, ToolResult(.done, screen: mail)))
        await world.shows(.working)
        task.send(.text("The note says cables."))
        task.finish(as: .reached)
        let report = await world.spoken(3)
        await until { report.isComplete }
        #expect(report.text == "The note says cables.")
        report.send(.started)
        await world.shows(.speaking)
        report.finish()
        await world.shows(.done)
        #expect(world.now.outcome == .done)
        #expect(Set(world.pilot.runs.map(\.turn.conversation)).count == 1)
    }
}
