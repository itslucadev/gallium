import Core
import Decider
import Foundation
import Models
import Pilot
import Session
import Synchronization

/// Something the user wants, typed or spoken.
struct Request: Sendable {
    enum Kind: Sendable { case new, retry }

    let text: String
    let origin: RequestOrigin
    /// Whether the user said it, as far as anybody can tell. What it continues can only lower that.
    let trust: Trust
    let language: Locale.Language
    var kind = Kind.new
    /// It was found to be risky before.
    var isRisky = false
}

/// A decision and the screen it was made for.
struct Decided: Sendable {
    let decision: Decision
    let screen: ScreenView?
}

/// The one request being worked on.
struct Run {
    enum Kind { case undecided, chat, task }

    let id: UUID
    let request: Request
    let start: ContinuousClock.Instant
    var kind = Kind.undecided
    /// Stays on for corrections of a risky request.
    var mustConfirm: Bool
    /// Continues a task that was interrupted.
    let continues: Bool
    /// Interrupted requests it continues whose risk nobody has judged yet. They are judged together with this one.
    let unjudged: [Exchange]
    var isJudged = false
    var exchange: Exchange
    /// How the last action ended.
    var lastAction: ToolResult.Outcome?
    var step: ToolCall?
    /// The line that grows with the answer.
    var entry: UUID?
    /// Text after an action begins on a new line.
    var needsBreak = false
    var screen: ScreenView?
    var task: Task<Void, Never>?
    /// While the sentence may still go on: nothing may be done, shown or said before it opens.
    var barrier: Barrier?
    /// What was done while the user was still speaking.
    var firstSteps: [Ahead.Step] = []

    /// The strictest of this request and everything it continues.
    var trust: Trust { exchange.trust }

    /// The decision model does not say which kind of risk it sees.
    var caution: Caution { mustConfirm ? .mustConfirm(.other) : .standard }
}

extension LiveSession {
    // MARK: Beginning and ending

    func submit(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if run != nil || output.isBusy, SpokenWords.isStop(text) { return stop() }
        if answerInquiry(typed: text) { return }
        if endsPause(text) { return parts.pilot.resume() }
        forgetPendingSpeech()
        language = Phrases.language(of: text, otherwise: language)
        begin(Request(text: text, origin: .typed, trust: .trusted, language: language))
    }

    /// Whether these words let a paused task go on. As a new request they would replace it instead.
    func endsPause(_ text: String) -> Bool {
        pauses.contains(.takeover) && inquiries.isEmpty && SpokenWords.isGoOn(text)
    }

    /// Whether the user had the chance to notice the pause before they began to speak. Without a measured start: no.
    func knewOfPause(at began: ContinuousClock.Instant?) -> Bool {
        guard let began, let takenOverAt else { return false }
        return began - takenOverAt >= rules.reactionTime
    }

    func retry() {
        guard run == nil, var request = failed?.request else { return }
        request.kind = .retry
        begin(request)
    }

    /// Accepts a request. It takes the place of a running one, which stops at once; a task is continued, not lost.
    /// - Parameters:
    ///   - steps: What was done for it already.
    ///   - onTrial: The sentence may still go on, see `Trial`.
    @discardableResult
    func begin(
        _ request: Request, _ decided: Decided? = nil, steps: [Ahead.Step] = [], onTrial: Bool = false
    ) -> UUID {
        // Nobody has asked for that one yet, so there is nothing to continue.
        withdrawTrial()
        let continuesTask = run.map { $0.kind != .chat } ?? false
        var unjudged: [Exchange] = []
        if let run, continuesTask, !run.isJudged || !run.unjudged.isEmpty { unjudged = run.unjudged + [run.exchange] }
        let mustConfirm = request.isRisky || run?.mustConfirm == true
        let isInterrupting = run != nil
        endRun(.interrupted)
        var exchange = Exchange(id: UUID(), request: request.text, trust: request.trust)
        if let last = conversation.exchanges.last {
            let continuesLast = isInterrupting || request.kind == .retry || SpokenWords.isGoOn(request.text)
            if continuesLast { exchange.continues = last.continues.union([last.id]) }
            // Nobody else's request becomes the user's by being corrected or repeated, nor the other way round.
            if continuesLast || SpokenWords.isRepeat(request.text) { exchange.trust = request.trust.and(last.trust) }
        }
        if !onTrial { accept(request) }
        machine.handle(.requestAccepted)
        // Somebody may be speaking again already.
        if !onTrial, ears.speech != nil { machine.handle(.speechStarted) }

        let id = exchange.id
        run = Run(
            id: id, request: request, start: clock.now(), mustConfirm: mustConfirm, continues: continuesTask,
            unjudged: unjudged, exchange: exchange)
        run?.barrier = onTrial ? Barrier() : nil
        run?.firstSteps = steps
        for step in steps { record(step.call, step.result) }
        run?.task = Task {
            await RunScope.$run.withValue(id) { await work(on: id, decided) }
        }
        publish()
        return id
    }

    /// From here on the user sees that this is what Gallium works on.
    func accept(_ request: Request) {
        if request.origin != .typed { feedback.wasTaken(at: clock.now()) }
        silence()
        prepareForRequest()
        output.isMuted = false
        if request.kind == .new { show(request.text, from: .user) }
    }

    /// Waits until the sentence is over. False if it became another one.
    private func isSpoken(_ id: UUID) async -> Bool {
        if let barrier = run?.barrier, run?.id == id, await !barrier.isOpen { return false }
        return isCurrent(id)
    }

    /// Cancels the running request and keeps what it did for the context.
    @discardableResult
    func endRun(_ ending: Exchange.Ending) -> Bool {
        guard var run else { return false }
        run.exchange.ending = ending
        // An answered request that nobody judged leaves nothing open: it ran without caution itself, the next one is
        // judged with the answer, and the pilot judges every action.
        run.exchange.isTalk = run.kind == .chat || ending == .finished(.answered)
        run.exchange.isLookingOnly = run.kind == .chat
        if run.mustConfirm {
            run.exchange.risk = .found
        } else if !run.exchange.isTalk {
            run.exchange.risk = run.isJudged ? .none : .unjudged
        }
        // First, so that whatever the cancelled task still sends or asks finds nothing.
        self.run = nil
        // Without a task there is nothing to go on with.
        pauses.remove(.takeover)
        isLookFresh = false
        conversation.add(run.exchange)
        run.task?.cancel()
        dropInquiries()
        switch ending {
        case .interrupted, .stopped: time(.cancelled, run)
        case .failed: time(.failed, run)
        case .running, .finished: time(.finished, run)
        }
        return true
    }

    private func finish(_ id: UUID, _ outcome: RequestOutcome) {
        guard isCurrent(id) else { return }
        flushVoice()
        endRun(.finished(outcome))
        showEnd(outcome)
        publish()
    }

    private func fail(_ id: UUID, _ error: any Error) {
        guard isCurrent(id), let run else { return }
        var request = run.request
        request.isRisky = run.mustConfirm
        // Only the type: the error itself may contain what the user said.
        let problem = error as? Problem ?? .unexpected(detail: String(describing: type(of: error)))
        endRun(.failed)
        silence()
        failed = (request, problem)
        machine.handle(.failed(problem))
        if ears.speech != nil { machine.handle(.speechStarted) }
        publish()
    }

    private func isCurrent(_ id: UUID) -> Bool { run?.id == id && !Task.isCancelled }

    // MARK: The path of every request

    private func work(on id: UUID, _ given: Decided?) async {
        guard let request = run?.request, let unjudged = run?.unjudged, isCurrent(id) else { return }

        let decided: Decided
        if let given, unjudged.isEmpty {
            decided = given
        } else {
            // A correction such as "only the old ones" is harmless only without what it corrects.
            let text = (unjudged.map(\.request) + [request.text]).joined(separator: "\n")
            decided = await decide(text, origin: request.origin, screen: look())
            guard isCurrent(id) else { return }
            take(decided.decision)
        }
        // A look that began before the request must not change the controls under a direct action.
        var newest: ScreenView?
        switch decided.decision.route {
        case .act(.click), .askFirst(.click), .act(.type), .askFirst(.type): newest = await lastLook?.value
        default: break
        }
        guard isCurrent(id), let run else { return }
        self.run?.screen = decided.screen
        time(.decided, run)

        var route = decided.decision.route
        if case .act(let call) = route, !isStillThere(call, decided.screen, newest) { route = .mainModel }
        if case .askFirst(let call?) = route, !isStillThere(call, decided.screen, newest) { route = .askFirst(nil) }
        // Without an answer in time nobody has judged anything.
        self.run?.isJudged = decided.decision.source != .none
        // The route says nothing about risk if the request looks like a question.
        let isRisky = decided.decision.judgements?.isRisky.answer
        if case .askFirst = route {
            self.run?.mustConfirm = true
        } else if isRisky == true {
            self.run?.mustConfirm = true
        } else if isRisky == false {
            conversation.wereJudgedHarmless(unjudged.map(\.id))
        }

        if let step = run.firstSteps.last, route == .act(step.call) { return await concludeFirstSteps(id, step) }
        if run.continues { return await askMainModel(id, for: .task) }
        switch route {
        case .chat: await askMainModel(id, for: .chat)
        case .act(let call), .askFirst(let call?): await act(id, call)
        case .askFirst(nil): await askMainModel(id, for: .task)
        // Nobody judged what it is, so it stays open whether the model acts. Requests made on purpose are never ignored.
        case .mainModel, .ignore:
            await askMainModel(id, for: decided.decision.judgements?.kind.answer == .task ? .task : .undecided)
        }
    }

    /// Asks the decision model. Without an answer in time there is a careful decision.
    func decide(_ text: String, origin: RequestOrigin, screen: ScreenView?) async -> Decided {
        let isRecent = lastAnswer.map { clock.now() - $0.at < rules.conversationPause } ?? false
        let request = DecisionRequest(
            text, origin: origin, lastAnswer: inquiries.first?.question ?? (isRecent ? lastAnswer?.text : nil),
            screen: screen)
        let decision = await clock.limit(rules.decisionLimit) { [parts] in try? await parts.decider.decide(request) }
        return Decided(decision: decision ?? .undecided(origin, gap: .unreachable), screen: screen)
    }

    /// Books the cost and shows the notice, which the decision model gives only once.
    func take(_ decision: Decision) {
        if let used = decision.usage { add(used) }
        if let problem = decision.notice { notice = problem }
        if decision.isJudged { feedback.wasJudged() }
    }

    /// Whether a control still is what it was when the decision was made.
    private func isStillThere(_ call: ToolCall, _ then: ScreenView?, _ now: ScreenView?) -> Bool {
        let id: String
        switch call {
        case .click(.element(let target), _), .type(_, into: .element(let target)?): id = target
        default: return true
        }
        // "Type hello" means where the cursor was. If it went on, so did the user.
        if case .type = call, then?.cursor == id, now?.cursor != id { return false }
        let element = then?.elements.first { $0.id == id }
        return element != nil && element == now?.elements.first { $0.id == id }
    }

    // MARK: One direct action

    private func act(_ id: UUID, _ call: ToolCall) async {
        guard let before = run else { return }
        markAsTask()
        run?.step = call
        publish()
        let result = await parts.pilot.tools(
            before.caution, for: before.request.text, trust: before.trust,
            clearance: before.barrier?.clearance ?? .given
        ).run(call)
        guard await isSpoken(id) else { return }
        record(call, result)
        let step = call.summary(on: before.screen, maxLength: rules.maxTypedLength)
        switch result.outcome {
        case .refused:
            say(phrases.text("report.notDone", in: before.request.language))
            finish(id, .notDone)
        case .failed:
            await askMainModel(id, for: .task, note: Prompts.failedStep(step))
        case .done:
            let hasWorked = await didWork(id, call, before: before.screen, after: result.screen)
            guard isCurrent(id) else { return }
            if hasWorked {
                // The user sees it. Words would only be in the way.
                finish(id, .done)
            } else {
                await askMainModel(id, for: .task, note: Prompts.unconfirmedStep(step))
            }
        }
    }

    /// The whole request was done while the user was still speaking.
    private func concludeFirstSteps(_ id: UUID, _ step: Ahead.Step) async {
        let hasWorked = await didWork(id, step.call, before: step.before, after: step.result.screen)
        guard await isSpoken(id) else { return }
        if hasWorked { return finish(id, .done) }
        let summary = step.call.summary(on: step.before, maxLength: rules.maxTypedLength)
        await askMainModel(id, for: .task, note: Prompts.unconfirmedStep(summary))
    }

    /// Looks a second time if the effect is not there yet. No answer counts as not confirmed.
    private func didWork(_ id: UUID, _ call: ToolCall, before: ScreenView?, after: ScreenView?) async -> Bool {
        guard let request = run?.request.text else { return false }
        var after = after
        for isRetry in [false, true] {
            if isRetry {
                try? await clock.sleep(rules.settleTime)
                after = nil
            }
            guard isCurrent(id) else { return false }
            if after == nil { after = await look() }
            guard isCurrent(id) else { return false }
            guard let after else { continue }
            let judgement = await clock.limit(rules.decisionLimit) { [parts] in
                try? await parts.decider.didWork(call, for: request, before: before ?? ScreenView(), after: after)
            }
            if judgement?.answer == true { return true }
        }
        return false
    }

    // MARK: The main model

    private func askMainModel(_ id: UUID, for kind: Run.Kind, note: String? = nil) async {
        guard isCurrent(id) else { return }
        run?.kind = kind
        // The model reads about unfinished requests and may continue them, also after a plain "go on".
        if kind != .chat, conversation.hasOpenRisk { run?.mustConfirm = true }
        if kind != .chat, conversation.hasOpenUntrusted { run?.exchange.trust = .untrusted }
        guard let current = run else { return }
        if kind == .task { markAsTask() }
        publish()

        var notes: [String] = []
        switch current.request.kind {
        case .new: if current.continues { notes.append(Prompts.correction) }
        case .retry: notes.append(Prompts.retry)
        }
        if kind == .chat { notes.append(Prompts.question) }
        if kind != .chat, current.mustConfirm { notes.append(Prompts.risky) }
        if let note {
            notes.append(note)
        } else if !current.firstSteps.isEmpty {
            notes.append(
                Prompts.firstSteps(
                    current.exchange.steps.joined(separator: "; "),
                    before: current.firstSteps.first?.before?.frontApp?.untrusted(rules.maxTypedLength)))
        }

        if maySpeak {
            Task { [voice = parts.voice, language = current.request.language] in
                await voice.prepare(language: language)
            }
        }
        do {
            let model = try await parts.mainModel()
            guard isCurrent(id) else { return }
            let turn = Turn(
                conversation: conversation.id, instructions: Prompts.instructions,
                messages: conversation.messages(
                    for: current.request.text, trust: current.request.trust, notes: notes), model: model.name)
            run?.exchange.reachedMainModel = true
            let taskEnd = Mutex<TaskEnd?>(nil)
            let events = parts.pilot.run(
                turn, on: kind == .chat ? model.route.lookingOnly : model.route, caution: current.caution,
                trust: current.trust, clearance: current.barrier?.clearance ?? .given
            ) { end in taskEnd.withLock { $0 = end } }
            for try await event in events {
                guard await isSpoken(id) else { return }
                handle(event)
                publish()
            }
            guard await isSpoken(id) else { return }
            conclude(id, taskEnd.withLock { $0 }, afterDirect: note == nil ? nil : current.lastAction)
        } catch is CancellationError {
            // The emergency brake: the pilot stopped by itself.
            guard await isSpoken(id) else { return }
            stop()
            publish()
        } catch {
            guard await isSpoken(id) else { return }
            if note != nil, run?.exchange.answer.isBlank == true, current.lastAction == .done {
                // The direct action was done, only its effect is unknown. That is the news, not the missing model.
                notice = error as? Problem
                conclude(id, as: .unconfirmed)
            } else {
                fail(id, error)
            }
        }
    }

    private func handle(_ event: PilotEvent) {
        switch event {
        case .text(let piece):
            guard let run else { return }
            if run.exchange.answer.isEmpty { time(.firstText, run) }
            say(piece)
        case .acted(let call, let result):
            // What was said so far belongs to the action, so it is spoken now.
            flushVoice()
            output.isMuted = false
            record(call, result)
        case .paused:
            markAsTask()
            machine.handle(.paused(.takeover))
            pauses.insert(.takeover)
            takenOverAt = clock.now()
        case .resumed:
            machine.handle(.resumed(.takeover))
            pauses.remove(.takeover)
        case .usage(let used):
            add(used)
        }
    }

    /// The pilot knows what was seen. A pilot that does not say how the task ended does not vouch for it.
    /// - Parameter direct: The result of a direct action that was not confirmed before the model took over.
    private func conclude(_ id: UUID, _ end: TaskEnd?, afterDirect direct: ToolResult.Outcome?) {
        switch end {
        case nil, .notReached(.unverified): conclude(id, as: .unconfirmed)
        case .reached: conclude(id, as: .done)
        // The model only talked, so nothing has changed about the direct action.
        case .answered: conclude(id, as: direct.map { $0 == .done ? .unconfirmed : .notDone } ?? .answered)
        case .notReached(.refused), .notReached(.failed): conclude(id, as: .notDone)
        case .notReached(.gaveUp(let reason)):
            // Usually the model has said it already. For the user only; notes never repeat it.
            if run?.exchange.answer.isBlank == true { say(reason.singleLine.limited(rules.maxTypedLength)) }
            if run?.exchange.answer.isBlank == true { return conclude(id, as: .notDone) }
            finish(id, .notDone)
        }
    }

    private func conclude(_ id: UUID, as outcome: RequestOutcome) {
        guard let run else { return }
        let language = run.request.language
        switch outcome {
        case .answered:
            // Nothing done, nothing shown and nothing said.
            guard !run.exchange.answer.isBlank || !run.exchange.plan.isEmpty else { return fail(id, Problem.stuck) }
        case .done: break
        case .unconfirmed:
            startNewLine()
            say(phrases.text("report.unconfirmed", in: language))
        case .notDone, .stopped:
            startNewLine()
            say(phrases.text("report.lastStepNotDone", in: language))
        }
        finish(id, outcome)
    }

    // MARK: Keeping track

    private func markAsTask() {
        run?.kind = .task
        machine.handle(.taskStarted)
    }

    private func record(_ call: ToolCall, _ result: ToolResult) {
        guard let run else { return }
        self.run?.needsBreak = true
        if let screen = result.screen { self.run?.screen = screen }
        switch call {
        case .look, .ask: return
        case .plan(let steps):
            guard result.outcome == .done else { return }
            let steps = steps.map { PlanStep($0.text.singleLine.limited(rules.maxPlanStepLength), isDone: $0.isDone) }
            self.run?.exchange.plan = steps
            plan = TaskPlan(id: run.id, steps: steps)
            return
        default: break
        }
        if run.lastAction == nil { time(.firstAction, run) }
        markAsTask()
        self.run?.lastAction = result.outcome
        self.run?.step = call
        let summary = call.summary(on: run.screen, maxLength: rules.maxTypedLength)
        self.run?.exchange.steps.append("\(summary) (\(result.outcome.rawValue))")
    }

    private func startNewLine() { run?.needsBreak = true }

    /// Adds to the answer, on the screen and aloud.
    private func say(_ piece: String) {
        guard var run, !piece.isEmpty else { return }
        var text = piece
        if run.needsBreak, !run.exchange.answer.isEmpty { text = "\n" + piece }
        run.needsBreak = false
        run.exchange.answer += text
        if let index = entries.firstIndex(where: { $0.id == run.entry }) {
            entries[index].text += text
            lastAnswer = (entries[index].text, clock.now())
        } else {
            run.entry = show(piece, from: .assistant)
        }
        self.run = run
        // Nobody wants to hear the second half of a sentence after the dictation.
        if pauses.contains(.dictation) { output.isMuted = true }
        speak(text, for: run.id, in: run.request.language)
    }

    func time(_ step: SessionTiming.Step, _ run: Run) {
        measure(SessionTiming(step: step, elapsed: clock.now() - run.start))
    }

    // MARK: The screen

    /// Reads the screen, one reading after the other, since each one renumbers the controls.
    func look() async -> ScreenView? { await startLook().value }

    @discardableResult
    func startLook() -> Task<ScreenView?, Never> {
        let previous = lastLook
        let look = Task { [clock, rules, parts] in
            _ = await previous?.value
            let start = clock.now()
            lookTimes = (start, nil)
            let screen = await clock.limit(rules.lookLimit) { await parts.pilot.tools.run(.look).screen }
            lookTimes = (start, clock.now() - start)
            // Not during a request: the next one will be about another screen.
            if let screen, run == nil { Task { await parts.decider.prepare(for: screen) } }
            return screen
        }
        lastLook = look
        isLookFresh = true
        return look
    }
}
