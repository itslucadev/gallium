import Core
import Decider
import Foundation
import Models
import Pilot
import Session

/// Something the user wants, typed or spoken.
struct Request: Sendable {
    enum Kind: Sendable { case new, retry }

    let text: String
    let origin: RequestOrigin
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
    var exchange: Exchange
    var evidence = Evidence()
    var step: ToolCall?
    /// The line that grows with the answer.
    var entry: UUID?
    /// Text after an action begins on a new line.
    var needsBreak = false
    var screen: ScreenView?
    var task: Task<Void, Never>?

    /// The decision model does not say which kind of risk it sees.
    var caution: Caution { mustConfirm ? .mustConfirm(.other) : .standard }
}

/// What is known about whether the actions of a task worked.
struct Evidence: Sendable {
    private(set) var last: ToolResult.Outcome?
    private var wasSeen = false

    /// An effect was seen if the screen was read after the last action.
    mutating func record(_ call: ToolCall, _ result: ToolResult) {
        switch call {
        case .ask: break
        case .look: if result.outcome == .done { wasSeen = true }
        default:
            last = result.outcome
            wasSeen = result.screen != nil
        }
    }

    var outcome: RequestOutcome {
        switch last {
        case nil: .answered
        case .done: wasSeen ? .done : .unconfirmed
        case .refused, .failed: .notDone
        }
    }
}

extension LiveSession {
    // MARK: Beginning and ending

    func submit(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if run != nil || output.isBusy, SpokenWords.isStop(text) { return stop() }
        if answerInquiry(typed: text) { return }
        forgetPendingSpeech()
        language = Phrases.language(of: text, otherwise: language)
        begin(Request(text: text, origin: .typed, language: language))
    }

    func retry() {
        guard run == nil, var request = failed?.request else { return }
        request.kind = .retry
        begin(request)
    }

    /// Accepts a request. It takes the place of a running one, which stops at once; a task is continued, not lost.
    func begin(_ request: Request, _ decided: Decided? = nil) {
        let continuesTask = run.map { $0.kind != .chat } ?? false
        let mustConfirm = request.isRisky || (continuesTask && run?.mustConfirm == true)
        endRun(.interrupted)
        silence()
        prepareForRequest()
        output.isMuted = false
        if request.kind == .new { show(request.text, from: .user) }
        machine.handle(.requestAccepted)
        // Somebody may be speaking again already.
        if ears.speech != nil { machine.handle(.speechStarted) }

        let id = UUID()
        run = Run(
            id: id, request: request, start: clock.now(), mustConfirm: mustConfirm, continues: continuesTask,
            exchange: Exchange(id: id, request: request.text))
        run?.task = Task {
            await RunScope.$run.withValue(id) { await work(on: id, decided) }
        }
        publish()
    }

    /// Cancels the running request and keeps what it did for the context.
    @discardableResult
    func endRun(_ ending: Exchange.Ending) -> Bool {
        guard var run else { return false }
        run.exchange.ending = ending
        // First, so that whatever the cancelled task still sends or asks finds nothing.
        self.run = nil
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
        pauses.remove(.takeover)
        machine.handle(.failed(problem))
        if ears.speech != nil { machine.handle(.speechStarted) }
        publish()
    }

    private func isCurrent(_ id: UUID) -> Bool { run?.id == id && !Task.isCancelled }

    // MARK: The path of every request

    private func work(on id: UUID, _ given: Decided?) async {
        guard let request = run?.request, isCurrent(id) else { return }

        let decided: Decided
        if let given {
            decided = given
        } else {
            decided = await decide(request.text, origin: request.origin, screen: look())
            guard isCurrent(id) else { return }
            take(decided.decision)
        }
        // A look that began before the request must not change the controls under a direct action.
        let newest = await lastLook?.value
        guard isCurrent(id), let run else { return }
        self.run?.screen = decided.screen
        time(.decided, run)

        var route = decided.decision.route
        if case .act(let call) = route, !isStillThere(call, decided.screen, newest) { route = .mainModel }
        if case .askFirst(let call?) = route, !isStillThere(call, decided.screen, newest) { route = .askFirst(nil) }
        if case .askFirst = route { self.run?.mustConfirm = true }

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
        return Decided(decision: decision ?? .undecided(origin), screen: screen)
    }

    /// Books the cost and shows the notice, which the decision model gives only once.
    func take(_ decision: Decision) {
        if let used = decision.usage { add(used) }
        if let problem = decision.notice { notice = problem }
    }

    /// Whether a control still is what it was when the decision was made.
    private func isStillThere(_ call: ToolCall, _ then: ScreenView?, _ now: ScreenView?) -> Bool {
        guard case .click(.element(let id), _) = call else { return true }
        let element = then?.elements.first { $0.id == id }
        return element != nil && element == now?.elements.first { $0.id == id }
    }

    // MARK: One direct action

    private func act(_ id: UUID, _ call: ToolCall) async {
        guard let before = run else { return }
        markAsTask()
        run?.step = call
        publish()
        let result = await parts.pilot.tools(before.caution).run(call)
        guard isCurrent(id) else { return }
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
                say(phrases.did(call, on: before.screen, in: before.request.language))
                finish(id, .done)
            } else {
                await askMainModel(id, for: .task, note: Prompts.unconfirmedStep(step))
            }
        }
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
        guard isCurrent(id), let current = run else { return }
        run?.kind = kind
        if kind == .task { markAsTask() }
        publish()

        var notes: [String] = []
        switch current.request.kind {
        case .new: if current.continues { notes.append(Prompts.correction) }
        case .retry: notes.append(Prompts.retry)
        }
        if kind == .chat { notes.append(Prompts.question) }
        if current.mustConfirm { notes.append(Prompts.risky) }
        if let note { notes.append(note) }

        do {
            let model = try await parts.mainModel()
            guard isCurrent(id) else { return }
            let turn = Turn(
                conversation: conversation.id, instructions: Prompts.instructions,
                messages: conversation.messages(for: current.request.text, notes: notes), model: model.name)
            run?.exchange.reachedMainModel = true
            let events = parts.pilot.run(
                turn, on: kind == .chat ? model.route.lookingOnly : model.route, caution: current.caution)
            for try await event in events {
                guard isCurrent(id) else { return }
                handle(event)
                publish()
            }
            guard isCurrent(id) else { return }
            conclude(id, as: run?.evidence.outcome ?? .unconfirmed)
        } catch is CancellationError {
            // The emergency brake: the pilot stopped by itself.
            guard isCurrent(id) else { return }
            stop()
            publish()
        } catch {
            guard isCurrent(id) else { return }
            if note != nil, run?.exchange.answer.isBlank == true, run?.evidence.last == .done {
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
        case .resumed:
            machine.handle(.resumed(.takeover))
            pauses.remove(.takeover)
        case .usage(let used):
            add(used)
        }
    }

    /// The model is finished. What it claims counts only as far as there is evidence.
    private func conclude(_ id: UUID, as outcome: RequestOutcome) {
        guard let run else { return }
        let language = run.request.language
        switch outcome {
        case .answered:
            // Nothing done and nothing said.
            guard !run.exchange.answer.isBlank else { return fail(id, Problem.stuck) }
        case .done:
            if run.exchange.answer.isBlank { say(phrases.text("did.other", in: language)) }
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
        self.run?.evidence.record(call, result)
        self.run?.needsBreak = true
        if let screen = result.screen { self.run?.screen = screen }
        switch call {
        case .look, .ask: return
        default: break
        }
        if run.evidence.last == nil { time(.firstAction, run) }
        markAsTask()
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
        speak(text, for: run.id, in: run.request.language)
    }

    private func time(_ step: SessionTiming.Step, _ run: Run) {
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
            return await clock.limit(rules.lookLimit) { await parts.pilot.tools.run(.look).screen }
        }
        lastLook = look
        isLookFresh = true
        return look
    }
}
