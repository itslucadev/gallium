import Core
import Decider
import Foundation
import Models
import Pilot
import Session
import Testing

@testable import SessionLive

@Suite(.timeLimit(.minutes(1))) struct RequestTests {
    // MARK: Answers

    @Test func aQuestionIsAnsweredWithoutAnyAction() async {
        let world = await World()
        world.modelBox.agent = FakeInstalledAgent(calls: [.look, openNotes, .press("return")], answer: "Four.")
        world.decider.answer(.chat)
        await world.type("what is two plus two?")
        let run = await world.run(1)
        #expect(world.now.state == .thinking)

        // The model itself tries to act: only the look gets through.
        let tools = FakeToolbox()
        guard case .agent(let agent) = run.route else {
            Issue.record("wrong route")
            return
        }
        var answer = ""
        do {
            for try await case .text(let piece) in agent.run(run.turn, tools: tools) { answer += piece }
        } catch { Issue.record(error) }
        #expect(tools.calls == [.look])

        #expect(answer == "Four.")

        run.send(.text("Fo"), .text("ur."))
        run.finish()
        await world.shows(.done)
        #expect(world.lines == ["what is two plus two?", "Four."])
        #expect(world.now.outcome == .answered)
        #expect(world.pilot.actions.isEmpty)
        #expect(await !world.showed { $0.state == .working })
    }

    @Test func anApiModelGetsOnlyLookingForAQuestion() async throws {
        let forbidden = ToolRequest(id: "1", name: "click", arguments: #"{"element":"e1"}"#)
        let look = ToolRequest(id: "2", name: "look", arguments: "{}")
        let api = FakeModelAPI(replies: [[.toolRequest(forbidden), .toolRequest(look), .text("Hi")]])
        guard case .api(let limited) = ModelRoute.api(api).lookingOnly else {
            Issue.record("wrong route")
            return
        }
        var events: [ModelEvent] = []
        let turn = Turn(conversation: UUID(), instructions: "", messages: [])
        for try await event in limited.reply(to: turn, tools: ToolDefinition.all) { events.append(event) }

        #expect(events.dropFirst() == [.toolRequest(look), .text("Hi")])
        guard case .toolRequest(let changed)? = events.first else {
            Issue.record("no request")
            return
        }
        #expect(changed.id == "1")
        #expect(throws: MalformedToolRequest.self) { try ToolCall(changed) }
    }

    @Test func aFollowUpKeepsTheContext() async {
        let world = await World()
        world.decider.answer(.chat)
        await world.type("tell me about copper")
        let first = await world.run(1)
        first.send(.text("Copper is a reddish metal."))
        first.finish()
        await world.shows(.done)

        await world.type("make it shorter")
        let second = await world.run(2)
        #expect(second.turn.conversation == first.turn.conversation)
        #expect(second.turn.messages.map(\.role) == [.user, .assistant, .user])
        #expect(second.turn.messages.map(text)[0].contains("tell me about copper"))
        #expect(second.turn.messages.map(text)[1] == "Copper is a reddish metal.")
        #expect(second.lastMessage.hasSuffix("make it shorter"))
        #expect(world.decider.requests.last?.lastAnswer == "Copper is a reddish metal.")
    }

    @Test func anOldAnswerIsNoRunningConversationForTheDecisionModel() async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        await world.type("open Notes")
        await world.shows(.done)
        world.clock.advance(world.rules.conversationPause)
        await world.type("open Notes")
        await until { world.decider.requests.count == 2 }
        #expect(world.decider.requests[1].lastAnswer == nil)
    }

    @Test func theContextStaysBounded() {
        let rules = SessionRules()
        var conversation = Conversation(rules: rules)
        for number in 0..<200 {
            var exchange = Exchange(id: UUID(), request: "request \(number)")
            exchange.reachedMainModel = number.isMultiple(of: 2)
            exchange.answer = String(repeating: "a", count: 50_000)
            exchange.steps = Array(repeating: "click", count: 500)
            exchange.ending = .interrupted
            conversation.add(exchange)
        }
        let messages = conversation.messages(for: "now", notes: [])
        #expect(conversation.exchanges.count <= rules.maxExchanges)
        #expect(messages.reduce(0) { $0 + text($1).count } < 3 * rules.maxContextLength)
        #expect(text(messages.last!).hasSuffix("now"))
        for (one, next) in zip(messages, messages.dropFirst()) { #expect(one.role != next.role) }
    }

    @Test func startingOverForgetsEverything() async {
        let world = await World()
        let first = await world.startTask()
        await world.session.send(.startOver)
        #expect(await world.session.conversation.exchanges.isEmpty)
        await world.shows { $0.entries.isEmpty && $0.state == .idle }
        await until { first.isCancelled }
        await world.type("hello")
        let second = await world.run(2)
        #expect(second.turn.conversation != first.turn.conversation)
        #expect(second.turn.messages.count == 1)
        #expect(!second.lastMessage.contains("Anna"))
    }

    // MARK: Direct actions

    @Test(arguments: [
        ("please open the app Notes", "Opened Notes."), ("bitte öffne die App Notizen", "Notes ist offen."),
    ])
    func aSimpleRequestNeedsNoMainModel(request: String, report: String) async {
        let world = await World()
        world.modelBox.problem = .notSignedIn(service: "test")
        world.decider.answer(.act(openNotes))
        await world.type(request)
        await world.shows(.done)
        #expect(world.pilot.actions == [.init(call: openNotes, caution: .standard)])
        #expect(world.pilot.runs.isEmpty)
        #expect(world.lines == [request, report])
        #expect(world.now.outcome == .done)
        #expect(world.decider.requests.map(\.origin) == [.typed])
        #expect(world.decider.requests[0].screen == mail)
    }

    @Test func anEffectThatComesLateIsSeenOnTheSecondLook() async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        world.decider.check(false, true)
        await world.type("open Notes")
        await world.clock.finish(world.rules.settleTime)
        await world.shows(.done)
        #expect(world.decider.checks == 2)
        #expect(world.pilot.runs.isEmpty)
        #expect(world.pilot.actions.count == 1)
    }

    @Test func anUnconfirmedActionGoesToTheMainModel() async {
        let world = await World()
        world.decider.answer(.act(.click(.element("e1"), .single)))
        world.decider.check(false, nil)
        await world.type("click archive")
        await world.clock.finish(world.rules.settleTime)
        let run = await world.run(1)
        #expect(run.lastMessage.contains("could not see that it worked: single click at \"Archive\""))
        run.finish()
        await world.shows { $0.outcome != nil }
        #expect(world.pilot.actions.count == 1)
    }

    @Test func withoutMainModelAnUnconfirmedActionIsNotCalledDone() async {
        let world = await World()
        world.modelBox.problem = .notSignedIn(service: "test")
        world.decider.answer(.act(openNotes))
        world.decider.check(nil, nil)
        await world.type("open Notes")
        await world.clock.finish(world.rules.settleTime)
        await world.shows { $0.outcome == .unconfirmed }
        #expect(world.now.state == .idle)
        #expect(world.now.notice == .notSignedIn(service: "test"))
        #expect(world.lines.last == "I could not confirm that it worked. Please check.")
        #expect(await !world.showed { $0.state == .done })
    }

    @Test func aFailedActionGoesToTheMainModel() async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        world.pilot.onCall { $0 == .look ? ToolResult(.done, screen: mail) : ToolResult(.failed) }
        await world.type("open Notes")
        #expect(await world.run(1).lastMessage.contains("it failed: open_app com.apple.Notes"))
        #expect(world.decider.checks == 0)
    }

    @Test func aRefusedActionEndsTheRequest() async {
        let world = await World()
        world.decider.answer(.askFirst(openNotes))
        world.pilot.onCall { $0 == .look ? ToolResult(.done, screen: mail) : ToolResult(.refused) }
        await world.type("open Notes")
        await world.shows { $0.outcome == .notDone }
        #expect(world.now.state == .idle)
        #expect(world.lines.last == "I did not do that.")
        #expect(world.pilot.runs.isEmpty)
    }

    @Test func aControlThatChangedIsNotClicked() async {
        let world = await World()
        let click = ToolCall.click(.element("e1"), .single)
        let other = ScreenElement(id: "e1", role: "AXButton", label: "Delete", frame: .zero)
        // Someone speaks while the request is decided, and the new look renumbers the controls.
        world.decider.answer { [world] _ in
            world.pilot.onCall { _ in ToolResult(.done, screen: ScreenView(elements: [other])) }
            await world.session.startLook()
            return Decision(.act(click), source: .model)
        }
        await world.type("click archive")
        _ = await world.run(1)
        #expect(world.pilot.actions.isEmpty)
    }

    // MARK: Risk

    @Test func aRiskyActionCarriesTheHintAndTheSessionDoesNotAsk() async {
        let world = await World()
        world.decider.answer(.askFirst(openNotes))
        await world.type("open Notes")
        await world.shows(.done)
        #expect(world.pilot.actions == [.init(call: openNotes, caution: .mustConfirm(.other))])
        #expect(await !world.showed { $0.confirmation != nil })
    }

    @Test func aRiskyTaskCarriesTheHintAlsoIntoCorrectionsAndRetries() async {
        let world = await World()
        world.decider.answer(.askFirst(nil))
        await world.type("delete all old mails")
        #expect(await world.run(1).caution == .mustConfirm(.other))
        world.decider.answer(.mainModel)
        await world.type("only the ones from May")
        let second = await world.run(2)
        #expect(second.caution == .mustConfirm(.other))
        second.finish(Problem.offline)
        await world.shows(.error)
        await world.session.send(.retry)
        #expect(await world.run(3).caution == .mustConfirm(.other))
    }

    // MARK: Helpers that are missing, slow or failing

    @Test func withoutDecisionTheMainModelTakesOver() async {
        let world = await World()
        await world.type("open Notes")
        let run = await world.run(1)
        #expect(run.caution == .standard)
        guard case .agent(let agent) = run.route else {
            Issue.record("wrong route")
            return
        }
        #expect(agent is FakeInstalledAgent, "all tools stay available")
    }

    @Test func aSlowDecisionModelDoesNotBlock() async {
        let world = await World()
        world.decider.answer { request in
            try? await Task.sleep(for: .seconds(3_600))
            return .undecided(request.origin)
        }
        await world.type("open Notes")
        await until { world.decider.requests.count == 1 }
        await world.clock.finish(world.rules.decisionLimit)
        _ = await world.run(1)
    }

    @Test func aScreenThatCannotBeReadDoesNotBlock() async {
        let world = await World()
        world.pilot.onCall { _ in
            try? await Task.sleep(for: .seconds(3_600))
            return ToolResult(.failed)
        }
        await world.type("open Notes")
        await world.clock.finish(world.rules.lookLimit)
        _ = await world.run(1)
        #expect(world.decider.requests[0].screen == nil)
    }

    @Test func aNoticeOfTheDecisionModelIsShownUntilDismissed() async {
        let world = await World()
        let problem = Problem.invalidKey(service: "OpenRouter")
        world.decider.answer { _ in
            Decision(.mainModel, source: .none, notice: problem, usage: Usage(inputTokens: 5, costInUSD: 0.5))
        }
        await world.type("open Notes")
        let run = await world.run(1)
        await world.shows { $0.notice == problem }
        run.send(.usage(Usage(inputTokens: 10, outputTokens: 2, costInUSD: 0.25)), .text("Hi"))
        run.finish()
        await world.shows(.done)
        #expect(world.now.notice == problem)
        #expect(world.now.usage == Usage(inputTokens: 15, outputTokens: 2, costInUSD: 0.75))
        await world.session.send(.dismiss)
        await world.shows { $0.notice == nil && $0.state == .idle }
    }

    // MARK: Tasks

    @Test func aNewMessageCorrectsTheRunningTask() async {
        let world = await World()
        let first = await world.startTask()
        first.send(.text("I am writing."))
        await world.shows { $0.entries.last?.text == "I am writing." }
        // Even if it looks like a question or a simple action, it belongs to the task.
        world.decider.answer(.chat)
        await world.type("no, to Ben")
        let second = await world.run(2)
        await until { first.isCancelled }

        #expect(second.turn.conversation == first.turn.conversation)
        #expect(second.lastMessage.contains("write a mail to Anna"))
        #expect(second.lastMessage.contains("open_app com.apple.Notes (done)"))
        #expect(second.lastMessage.contains("Do not start over"))
        #expect(second.lastMessage.hasSuffix("no, to Ben"))
        guard case .agent(let agent) = second.route else {
            Issue.record("wrong route")
            return
        }
        #expect(agent is FakeInstalledAgent, "all tools stay available")
        #expect(world.now.state == .working)
        #expect(world.lines == ["write a mail to Anna", "I am writing.", "no, to Ben"])
    }

    @Test func aSecondMessageBeforeTheFirstWasUnderstoodLosesNothing() async {
        let world = await World()
        await world.type("open Notes")
        await world.type("and write hello")
        let run = await world.run(1)
        #expect(run.lastMessage.contains("\"open Notes\" was interrupted"))
        #expect(run.lastMessage.hasSuffix("and write hello"))
        await world.settle()
        #expect(world.pilot.runs.count == 1)
    }

    @Test func lateEventsOfACancelledTaskChangeNothing() async {
        let world = await World()
        let first = await world.startTask()
        await world.type("no, to Ben")
        let second = await world.run(2)
        await world.shows(.working)
        await world.settle()
        let before = world.now
        first.send(.text("late"), .paused, .acted(.press("return"), ToolResult(.failed)), .usage(Usage(inputTokens: 9)))
        first.finish(Problem.offline)
        let asked = await RunScope.$run.withValue(first.scope) {
            await world.contact.confirm(Confirmation(kind: .send, target: "Send"))
        }
        let question = await RunScope.$run.withValue(first.scope) { await world.contact.ask("Which one?") }
        #expect(!asked)
        #expect(question == nil)
        await world.settle()
        #expect(world.now == before)
        second.send(.text("Sent to Ben."))
        second.finish()
        await world.shows(.done)
    }

    @Test func stoppingEndsEverythingAtOnce() async {
        let world = await World()
        let run = await world.startTask()
        await world.session.send(.stop)
        await world.shows(.idle)
        #expect(world.now.outcome == .stopped)
        #expect(world.now.step == nil)
        await until { run.isCancelled }
        run.send(.text("late"))
        run.finish()
        await world.settle()
        #expect(world.now.state == .idle)
        #expect(world.lines == ["write a mail to Anna"])

        await world.type("go on")
        #expect(await world.run(2).lastMessage.contains("The user stopped the request \"write a mail to Anna\""))
    }

    @Test(arguments: ["stop", "Stopp!", "Hör auf.", "abbrechen", "Cancel"])
    func aTypedStopStopsTheTask(word: String) async {
        let world = await World()
        let run = await world.startTask()
        await world.type(word)
        await world.shows(.idle)
        await until { run.isCancelled }
        #expect(world.pilot.runs.count == 1)
    }

    // MARK: Honest reports

    @Test func aTaskIsDoneOnlyIfItsEffectWasSeen() async {
        let world = await World()
        let run = await world.startTask()
        run.send(.acted(.press("cmd+n"), ToolResult(.done)), .acted(.look, ToolResult(.done, screen: mail)))
        run.send(.text("The note is there."))
        run.finish()
        await world.shows(.done)
        #expect(world.now.outcome == .done)
        #expect(world.lines.last == "The note is there.")
    }

    @Test func aTaskWithoutACheckIsNotCalledDone() async {
        let world = await World()
        let run = await world.startTask()
        run.send(.acted(.press("cmd+n"), ToolResult(.done)), .text("All done!"))
        run.finish()
        await world.shows { $0.outcome == .unconfirmed }
        #expect(world.now.state == .idle)
        #expect(world.lines.last == "All done!\nI could not confirm that it worked. Please check.")
        #expect(await !world.showed { $0.state == .done })
    }

    @Test(arguments: [ToolResult.Outcome.refused, .failed])
    func aTaskWhoseLastStepWasNotDoneSaysSo(outcome: ToolResult.Outcome) async {
        let world = await World()
        let run = await world.startTask()
        run.send(.acted(.press("return"), ToolResult(outcome, screen: mail)), .text("Sent!"))
        run.finish()
        await world.shows { $0.outcome == .notDone }
        #expect(world.lines.last == "Sent!\nThe last step was not done.")
        #expect(world.now.state == .idle)
    }

    @Test func aModelThatDoesAndSaysNothingIsStuck() async {
        let world = await World()
        await world.type("hello")
        await world.run(1).finish()
        await world.shows(.error)
        #expect(world.now.problem == .stuck)
        #expect(world.now.problem?.nextStep == .help)
    }

    @Test func aFinishedRequestReturnsToIdle() async {
        let world = await World()
        world.decider.answer(.act(openNotes))
        await world.type("open Notes")
        await world.shows(.done)
        await world.clock.finish(world.rules.doneIsShown)
        await world.shows(.idle)
        #expect(world.now.entries.count == 2)
    }

    // MARK: Problems

    @Test(arguments: [
        (Problem.invalidKey(service: "a"), NextStep.enterKey(service: "a")),
        (.notSignedIn(service: "a"), .signIn(service: "a")), (.usageLimit(service: "a"), .changeProvider(service: "a")),
        (.offline, .checkNetwork), (.unavailable(service: "a"), .retry),
        (.permissionMissing(.screenRecording), .grant(.screenRecording)), (.stuck, .help),
        (.unexpected(detail: "a"), .retry),
    ])
    func everyProblemBecomesAStateWithANextStep(problem: Problem, step: NextStep) async {
        let world = await World()
        let run = await world.startTask()
        run.finish(problem)
        await world.shows(.error)
        #expect(world.now.problem == problem)
        #expect(problem.nextStep == step)

        await world.session.send(.retry)
        let again = await world.run(2)
        #expect(world.now.problem == nil)
        #expect(again.lastMessage.contains("another try"))
        #expect(again.lastMessage.contains("open_app com.apple.Notes (done)"))
        #expect(world.lines == ["write a mail to Anna"])
    }

    @Test func anUnknownErrorDoesNotLeakItsContent() async {
        struct Leak: Error { let said = "my secret" }
        let world = await World()
        let run = await world.startTask()
        run.finish(Leak())
        await world.shows(.error)
        #expect(world.now.problem == .unexpected(detail: "Leak"))
    }

    // MARK: Takeover

    @Test func aTakeoverPausesAndResumes() async {
        let world = await World()
        let run = await world.startTask()
        run.send(.paused)
        await world.shows(.paused)
        #expect(world.now.pauses == [.takeover])
        run.send(.resumed)
        await world.shows(.working)
        #expect(world.now.pauses.isEmpty)
    }

    @Test func resumingIsUpToThePilot() async {
        let world = await World()
        let run = await world.startTask()
        run.send(.paused)
        await world.shows(.paused)
        await world.session.send(.resume)
        #expect(world.pilot.resumes == 1)
        #expect(!run.isCancelled)
    }

    @Test func theEmergencyBrakeOfThePilotStopsEverything() async {
        let world = await World(voiceOff: false)
        let run = await world.startTask()
        run.send(.text("I am writing."))
        await world.spoken(1).send(.started)
        await world.shows(.speaking)
        run.finish(CancellationError())
        await world.shows(.idle)
        #expect(world.now.outcome == .stopped)
        await until { world.voice.stops == 1 }
    }

    @Test func aProblemFromElsewhereIsShownWithoutEndingTheTask() async {
        let world = await World()
        _ = await world.startTask()
        world.contact.report(.usageLimit(service: "ElevenLabs"))
        await world.shows { $0.notice == .usageLimit(service: "ElevenLabs") }
        #expect(world.now.state == .working)
    }
}
