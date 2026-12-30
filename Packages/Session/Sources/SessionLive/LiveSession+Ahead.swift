import Core
import Decider
import Foundation
import Hearing
import Pilot
import Session

/// What happens while somebody is still speaking, see ADR 0009.
///
/// Two things. *First steps* are harmless and easy to undo, and are done as soon as their words are said: "Open Safari"
/// in "Open Safari and look for flights". And in every short pause the request so far *begins on trial*: it looks,
/// judges and thinks, but whatever it would do or say waits for the end of the sentence. If the words stay the same, it
/// simply goes on. If not, it vanishes without a trace. Only Gallium's own pointer may already fly to its target.
///
/// Belongs to one utterance and is used by the session only.
final class Ahead {
    struct Step: Sendable {
        let call: ToolCall
        let result: ToolResult
        let before: ScreenView?
    }

    let utterance: UUID
    var steps: [Step] = []
    /// How many words, from the first one, belong to those steps, and which.
    var words: [String] = []
    /// The step that was clear in the last text too, as long as nothing followed.
    var candidate: FirstStep?
    /// The judgements about them, by their words.
    var judgements: [String: Task<Decided, Never>] = [:]
    /// Something did not fit, so the rest waits for the end.
    var isOver = false
    /// The user stopped everything in the middle of the sentence.
    var isStopped = false
    /// Nobody wanted it. A step that was on its way then is undone when it is there.
    var isAbandoned = false
    var isStepping = false
    /// Texts are looked at one after the other.
    var work: Task<Void, Never>?
    /// The last judgement about a whole text; the same text is not judged twice.
    var decided: (text: String, origin: RequestOrigin, task: Task<Decided, Never>)?
    var trial: Trial?

    init(_ utterance: UUID) { self.utterance = utterance }

    /// Whether these are the words that were acted on, and nothing that matters after them.
    func isAllDone(_ text: String) -> Bool {
        let said = Self.words(of: text)
        return !steps.isEmpty && isStart(of: said)
            && said.dropFirst(words.count).allSatisfy(SpokenWords.isPolite)
    }

    func isStart(of said: [String]) -> Bool {
        said.count >= words.count && zip(said, words).allSatisfy(SpokenWords.isSame)
    }

    static func words(of text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
}

/// A request that has begun before the end of the sentence is certain.
struct Trial {
    let run: UUID
    let text: String
    let trust: Trust
    let isHotkey: Bool
}

/// Opens once, or closes for good.
final class Barrier: Sendable {
    private let (answers, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private let answer: Task<Bool, Never>

    init() {
        answer = Task { [answers] in
            for await isOpen in answers { return isOpen }
            return false
        }
    }

    deinit { continuation.finish() }

    func open() { settle(true) }
    func close() { settle(false) }
    private func settle(_ isOpen: Bool) {
        continuation.yield(isOpen)
        continuation.finish()
    }

    /// Whether what waits here may go on.
    var isOpen: Bool { get async { await answer.value } }
    var clearance: Clearance { Clearance { _ in await self.isOpen } }
}

extension LiveSession {
    // MARK: Following the words

    /// Speech goes on or pauses. Only while nothing else is going on: a task is replaced and a question answered by
    /// complete sentences only.
    func goAhead(with utterance: Utterance, _ speech: Speech) {
        if ears.ahead?.utterance != utterance.id {
            abandonAhead()
            ears.ahead = Ahead(utterance.id)
        }
        guard let ahead = ears.ahead, !ahead.isStopped else { return }
        if let trial = ahead.trial, trial.text != utterance.text { withdrawTrial() }
        guard ahead.trial == nil, mayGoAhead(speech, utterance) else { return }
        let previous = ahead.work
        let epoch = ears.epoch
        ahead.work = Task {
            await previous?.value
            await takeFirstSteps(ahead, utterance, epoch)
            if utterance.isPause { await tryOut(ahead, utterance, epoch) }
        }
    }

    private func mayGoAhead(_ speech: Speech, _ utterance: Utterance) -> Bool {
        run == nil && ears.unjudged == 0 && inquiries.isEmpty && pauses.isEmpty && !isListeningPaused
            && !mayBeEcho(speech, began: utterance.began) && !SpokenWords.isFixed(utterance.text)
    }

    /// The speech this belongs to, unless it is over or anything has begun meanwhile.
    private func current(_ ahead: Ahead, _ utterance: Utterance, _ epoch: Int) -> Speech? {
        guard ears.epoch == epoch, ears.ahead === ahead, !ahead.isStopped, !Task.isCancelled, var speech = ears.speech,
            speech.utterance == utterance.id, mayGoAhead(speech, utterance)
        else { return nil }
        speech.voice = utterance.voice
        return speech
    }

    // MARK: First steps

    private func takeFirstSteps(_ ahead: Ahead, _ utterance: Utterance, _ epoch: Int) async {
        let said = Ahead.words(of: utterance.text)
        while !ahead.isOver, let speech = current(ahead, utterance, epoch) {
            guard ahead.isStart(of: said) else {
                // Recognition has changed its mind about words that were acted on.
                ahead.isOver = true
                return
            }
            let rest = said.dropFirst(ahead.words.count)
            guard let step = await parts.decider.firstStep(of: rest.joined(separator: " ")) else { return }
            let isClear =
                switch step.end {
                case .certain: true
                // A word may be cut off in the middle, so it has to stay the same for a moment.
                case .likely: utterance.isPause || ahead.candidate?.call == step.call
                case .open: utterance.isPause
                }
            ahead.candidate = step
            // Judged at first sight, so that the answer is there once it is clear.
            let judging = judge(step, speech, ahead)
            guard isClear, ahead.steps.last?.call != step.call else { return }

            // Exactly these words get the same judgement as a whole sentence: whether Gallium is meant, and the risk.
            let decided = await judging.value
            guard decided.decision.isJudged, decided.decision.route == .act(step.call) else {
                ahead.isOver = true
                return
            }
            let before = isLookFresh ? await lastLook?.value : nil
            guard current(ahead, utterance, epoch) != nil else { return }
            let start = clock.now()
            isLookFresh = false
            ahead.isStepping = true
            let result = await parts.pilot.tools(
                .standard, for: step.text, trust: speech.trust, clearance: .harmlessOnly
            ).run(step.call)
            ahead.isStepping = false
            measure(SessionTiming(step: .firstStep, elapsed: clock.now() - start))
            // Also if it was cut short: the app may be in front already.
            if ahead.isAbandoned {
                return undoFirstSteps(ahead.steps + [Ahead.Step(call: step.call, result: result, before: before)])
            }
            guard result.outcome == .done else {
                ahead.isOver = true
                return
            }
            // Done is done, also if the sentence has ended meanwhile.
            ahead.steps.append(Ahead.Step(call: step.call, result: result, before: before))
            ahead.words += rest.prefix(step.words)
            ahead.candidate = nil
            if let screen = result.screen, run == nil {
                lastLook = Task { screen }
                isLookFresh = true
            }
        }
    }

    private func judge(_ step: FirstStep, _ speech: Speech, _ ahead: Ahead) -> Task<Decided, Never> {
        let origin: RequestOrigin = speech.isHotkey ? .hotkey : .speech
        let key = "\(origin) \(step.text)"
        if let known = ahead.judgements[key] { return known }
        let task = Task {
            let decided = await decide(step.text, origin: origin, screen: nil)
            take(decided.decision)
            return decided
        }
        ahead.judgements[key] = task
        return task
    }

    /// Nobody wanted the first steps after all: "Open Safari ... not". A page stays open in its tab, the app that was
    /// in front comes back.
    func undoFirstSteps(_ steps: [Ahead.Step]) {
        let first = steps.first {
            switch $0.call {
            case .openApp, .openURL: true
            default: false
            }
        }
        guard let first, let before = first.before?.frontApp, first.call != .openApp(before),
            steps.last?.result.screen?.frontApp != before
        else { return }
        isLookFresh = false
        let tools = parts.pilot.tools(.standard, for: "", trust: .untrusted, clearance: .harmlessOnly)
        Task { _ = await tools.run(.openApp(before)) }
    }

    // MARK: On trial

    /// Begins the request that the words make so far. Nothing of it can be seen but that Gallium thinks.
    private func tryOut(_ ahead: Ahead, _ utterance: Utterance, _ epoch: Int) async {
        // Later words may be on their way already, or everything is done.
        guard let speech = current(ahead, utterance, epoch), heard == utterance.text,
            !ahead.isAllDone(utterance.text)
        else { return }
        let judging = judgement(of: utterance.text, speech, ahead)
        lookAgainIfQuick()
        let decided = await judging.value
        guard current(ahead, utterance, epoch) != nil, heard == utterance.text, ahead.trial == nil,
            decided.decision.isJudged, speech.isHotkey || decided.decision.route != .ignore
        else { return }
        let request = Request(
            text: utterance.text, origin: speech.isHotkey ? .hotkey : .speech, trust: speech.trust,
            language: utterance.language ?? Phrases.language(of: utterance.text, otherwise: language))
        let id = begin(request, decided, steps: ahead.steps, onTrial: true)
        ahead.trial = Trial(run: id, text: utterance.text, trust: speech.trust, isHotkey: speech.isHotkey)
        trialEnds?.cancel()
        // Speech always ends some time. If nobody says so, the request must not hang.
        trialEnds = Task { [clock, rules, weak self] in
            guard (try? await clock.sleep(rules.trialLasts)) != nil, !Task.isCancelled else { return }
            await self?.trialTimedOut(id)
        }
        publish()
    }

    /// The main model gets the screen with the request, so it is read while the request is judged. In a large window
    /// that takes longer than the judgement and would only be in the way.
    private func lookAgainIfQuick() {
        guard let times = lookTimes, let took = times.took, took < rules.quickLook,
            clock.now() - times.began > rules.oldLook
        else { return }
        startLook()
    }

    /// The judgement about a whole text. The words of a pause are often the final ones, and are not judged twice.
    func decide(_ text: String, _ speech: Speech, _ ahead: Ahead) async -> Decided {
        await judgement(of: text, speech, ahead).value
    }

    private func judgement(of text: String, _ speech: Speech, _ ahead: Ahead) -> Task<Decided, Never> {
        let origin: RequestOrigin = speech.isHotkey ? .hotkey : .speech
        if let known = ahead.decided, known.text == text, known.origin == origin { return known.task }
        let look = run == nil ? isLookFresh ? lastLook : startLook() : nil
        let task = Task {
            let screen = await look?.value
            let decided = await decide(text, origin: origin, screen: screen)
            take(decided.decision)
            return decided
        }
        ahead.decided = (text, origin, task)
        return task
    }

    /// The sentence is over. If the request on trial is the right one, it goes on.
    func confirmTrial(_ text: String, _ speech: Speech) -> Bool {
        guard let trial = ears.ahead?.trial, let run, run.id == trial.run else { return false }
        guard trial.text == text, trial.trust == speech.trust, trial.isHotkey == speech.isHotkey else {
            withdrawTrial()
            return false
        }
        trialEnds?.cancel()
        ears.ahead = nil
        releaseVoice()
        noteVoice(of: speech)
        language = run.request.language
        accept(run.request)
        self.run?.barrier = nil
        run.barrier?.open()
        return true
    }

    /// As if the request had never begun.
    func withdrawTrial() {
        guard let trial = ears.ahead?.trial else { return }
        ears.ahead?.trial = nil
        trialEnds?.cancel()
        guard let run, run.id == trial.run else { return }
        self.run = nil
        isLookFresh = false
        run.barrier?.close()
        run.task?.cancel()
        // Perhaps nobody meant Gallium, or somebody else spoke. The next request must not go on with any of it.
        conversation.forgetWhatOthersKeep()
        machine.handle(.stopped)
        if let speech = ears.speech { machine.handle(speech.isHotkey ? .heldSpeechStarted : .speechStarted) }
        time(.withdrawn, run)
        getReady()
    }

    private func trialTimedOut(_ id: UUID) {
        guard ears.ahead?.trial?.run == id else { return }
        withdrawTrial()
        publish()
    }

    /// The speech came to nothing.
    func abandonAhead() {
        guard let ahead = ears.ahead else { return }
        withdrawTrial()
        ears.ahead = nil
        ahead.isAbandoned = true
        ahead.work?.cancel()
        if !ahead.isStepping { undoFirstSteps(ahead.steps) }
    }

    // MARK: Getting ready

    /// Starts what the main model needs, so that the first answer does not wait for it.
    func getReady() {
        Task { [parts, id = conversation.id] in
            guard let model = try? await parts.mainModel() else { return }
            await parts.pilot.prepare(
                conversation: id, instructions: Prompts.instructions, on: model.route, model: model.name)
        }
    }
}
