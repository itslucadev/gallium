import Core
import Decider
import Foundation
import Session

/// Connects hearing, decision model, main model, pilot and voice, and owns the conversation and the app state.
///
/// Everything that happens carries the id of what it belongs to: a request, a piece of speech, a spoken answer. Whatever
/// arrives for an id that is over is dropped, so late events of a cancelled task change nothing.
public actor LiveSession: SessionController {
    let parts: SessionParts
    let clock: SessionClock
    let rules: SessionRules
    let phrases: Phrases
    let measure: @Sendable (SessionTiming) -> Void
    nonisolated let broadcast: Broadcast

    var machine: StateMachine
    var conversation: Conversation
    var language: Locale.Language

    // Shown to the user.
    var entries: [Entry] = []
    /// Stays until all of it is done and something new begins.
    var plan: TaskPlan?
    var usage = Usage()
    var pauses: Set<PauseReason> = []
    /// When the user last took over the mouse.
    var takenOverAt: ContinuousClock.Instant?
    var outcome: RequestOutcome?
    var notice: Problem?
    var hearingStatus = HearingStatus.off
    var isMicrophoneOpen = false
    var heard: String?

    // One part each; the extensions hold the code.
    var run: Run?
    /// The request that failed last, until it is dismissed or something new begins.
    var failed: (request: Request, problem: Problem)?
    var inquiries: [Inquiry] = []
    var output = VoiceState()
    var ears = HearingState()
    var feedback: SpeechFeedback
    /// Drops the words of ignored speech in time.
    var forgetting: Task<Void, Never>?
    /// Hearing pauses by itself, or a call is running.
    var isListeningPaused = false
    /// The voice was taught with another microphone only.
    var isVoiceprintElsewhere = false
    /// The last reading of the screen; there is never more than one at a time.
    var lastLook: Task<ScreenView?, Never>?
    /// When that began, and how long it took.
    var lookTimes: (began: ContinuousClock.Instant, took: Duration?)?
    /// Ends a request on trial that nobody confirms.
    var trialEnds: Task<Void, Never>?
    /// Whether nothing has worked with the screen since `lastLook` began.
    var isLookFresh = false
    /// When Gallium last said or finished something.
    var lastAnswer: (text: String, at: ContinuousClock.Instant)?

    var isStarted = false
    private var dismissal: Task<Void, Never>?
    /// Set while a voice still reads out the end of a request that must not be shown as done.
    private var endsQuietly = false

    /// - Parameter measure: Gets the time of every step, never any content.
    public init(_ parts: SessionParts, measure: @escaping @Sendable (SessionTiming) -> Void = SessionTiming.log) {
        self.init(parts, clock: .live(), rules: SessionRules(), phrases: Phrases(), measure: measure)
    }

    init(
        _ parts: SessionParts, clock: SessionClock, rules: SessionRules, phrases: Phrases,
        measure: @escaping @Sendable (SessionTiming) -> Void
    ) {
        self.parts = parts
        self.clock = clock
        self.rules = rules
        self.phrases = phrases
        self.measure = measure
        let switches = parts.settings.current.switches
        machine = StateMachine(switches: switches)
        conversation = Conversation(rules: rules)
        feedback = SpeechFeedback(rules: rules)
        language = Locale.current.language
        broadcast = Broadcast(SessionSnapshot(switches: switches))
        parts.contact.connect(self)
    }

    /// Begins to listen, with the microphone off only while the talk key is held, and follows the settings. Call it once.
    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        let changes = parts.settings.changes()
        Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.adoptSettings()
            }
        }
        let brakes = parts.emergencyStops()
        Task { [weak self] in
            for await _ in brakes {
                guard let self else { return }
                await self.brake()
            }
        }
        let listening = parts.hearing.snapshots()
        Task { [weak self] in
            for await snapshot in listening {
                guard let self else { return }
                await self.follow(snapshot)
            }
        }
        getReady()
        await updateHearing()
    }

    // MARK: SessionController

    public nonisolated func snapshots() -> AsyncStream<SessionSnapshot> { broadcast.stream() }

    public func send(_ command: SessionCommand) async {
        switch command {
        case .submit(let text): submit(text)
        case .micOff(let isOff):
            parts.settings.update { $0.switches.micOff = isOff }
            await setMicOff(isOff)
        case .voiceOff(let isOff):
            parts.settings.update { $0.switches.voiceOff = isOff }
            setVoiceOff(isOff)
        case .confirm(let id, let isYes): confirm(id, isYes)
        // The pilot goes on where it was and says so with an event.
        case .resume: parts.pilot.resume()
        case .stop: stop()
        case .startOver: startOver()
        case .talk(let isDown):
            talk(isDown)
            publish()
            // With the switch off nothing else would try again.
            if isDown, machine.switches.micOff, ears.mayTryAgain { await updateHearing() }
            if ears.talkKeyIsDown == isDown { await parts.hearing.talk(isDown) }
        case .listenDuringCall: await parts.hearing.listenDuringCall()
        case .retry: retry()
        case .dismiss: dismiss()
        case .claimSpeech(let id): claimSpeech(id)
        case .closeSpeechNotice(let id): feedback.close(id)
        }
        publish()
    }

    func report(_ problem: Problem) {
        notice = problem
        publish()
    }

    // MARK: Switches and pauses

    /// The current value counts and not the one of the event, which may be older than the last command.
    private func adoptSettings() async {
        let switches = parts.settings.current.switches
        if switches.voiceOff != machine.switches.voiceOff { setVoiceOff(switches.voiceOff) }
        if switches.micOff != machine.switches.micOff { await setMicOff(switches.micOff) }
        publish()
    }

    private func setMicOff(_ isOff: Bool) async {
        machine.handle(.micOff(isOff))
        if isOff { goDeaf() }
        publish()
        await updateHearing()
    }

    private func setVoiceOff(_ isOff: Bool) {
        if isOff { silence() }
        machine.handle(.voiceOff(isOff))
    }

    /// Hearing notices calls and releases the microphone by itself.
    func setCall(_ isRunning: Bool) {
        guard isRunning != pauses.contains(.call) else { return }
        machine.handle(isRunning ? .paused(.call) : .resumed(.call))
        if isRunning {
            pauses.insert(.call)
            // The others in the call must not hear Gallium either. First, or the voice would go on for a moment.
            silence()
            forgetSpeech()
        } else {
            pauses.remove(.call)
        }
    }

    /// Hearing leaves out what is dictated by itself. Speech from just before is still on its way, so it is not forgotten.
    func setDictation(_ isRunning: Bool) {
        guard isRunning != pauses.contains(.dictation) else { return }
        machine.handle(isRunning ? .paused(.dictation) : .resumed(.dictation))
        if isRunning {
            pauses.insert(.dictation)
            // The other app would write it down. The rest of the answer is text only.
            interruptVoice()
        } else {
            pauses.remove(.dictation)
        }
    }

    var maySpeak: Bool { !machine.switches.voiceOff && pauses.isDisjoint(with: [.call, .dictation]) }

    // MARK: End of a request

    /// The emergency brake.
    func stop() {
        forgetPendingSpeech()
        ears.ahead?.isStopped = true
        ears.ahead?.work?.cancel()
        withdrawTrial()
        if endRun(.stopped) { outcome = .stopped }
        silence()
        failed = nil
        heard = nil
        feedback.forgetWords()
        dismissal?.cancel()
        machine.handle(.stopped)
    }

    /// The keys were pressed somewhere on the Mac. With nothing to stop they were meant for another app.
    private func brake() {
        guard run != nil || output.isBusy || machine.state == .listening else { return }
        stop()
        publish()
    }

    private func startOver() {
        stop()
        conversation = Conversation(rules: rules)
        entries = []
        plan = nil
        lastAnswer = nil
        outcome = nil
    }

    private func dismiss() {
        notice = nil
        guard run == nil else { return }
        outcome = nil
        failed = nil
        machine.handle(.dismissed)
    }

    /// Shows how a request ended. Only what was answered or confirmed gets the state done.
    func showEnd(_ outcome: RequestOutcome) {
        self.outcome = outcome
        dismissal?.cancel()
        switch outcome {
        case .answered, .done:
            machine.handle(.finished)
            if !output.isBusy { scheduleDismissal() }
        case .unconfirmed, .notDone, .stopped:
            // Without a request there would be no speaking state, so a voice about to begin comes first.
            endsQuietly = output.isBusy && !output.isAudible
            if !endsQuietly { endQuietly() }
        }
    }

    /// Call it when the voice became audible or silent.
    func voiceChanged() {
        if endsQuietly { endQuietly() }
        if !output.isBusy, machine.state == .done { scheduleDismissal() }
    }

    func prepareForRequest() {
        dismissal?.cancel()
        endsQuietly = false
        outcome = nil
        failed = nil
        if plan?.isDone == true { plan = nil }
        heard = nil
    }

    private func endQuietly() {
        endsQuietly = false
        machine.handle(.finished)
        machine.handle(.dismissed)
    }

    private func scheduleDismissal() {
        dismissal?.cancel()
        dismissal = Task { [clock, rules, weak self] in
            guard (try? await clock.sleep(rules.doneIsShown)) != nil, !Task.isCancelled else { return }
            await self?.doneWasShown()
        }
    }

    private func doneWasShown() {
        guard run == nil, machine.state == .done else { return }
        machine.handle(.dismissed)
        publish()
    }

    // MARK: Showing

    func publish() {
        let inquiry = inquiries.first
        broadcast.send(
            SessionSnapshot(
                state: machine.state, switches: machine.switches, problem: machine.problem, entries: entries,
                plan: plan,
                confirmation: inquiry?.confirmation, question: inquiry?.question, answerBy: inquiry?.answerBy,
                wasYesIgnored: inquiry?.wasYesIgnored ?? false,
                wasAnswerIgnored: inquiry?.wasAnswerIgnored ?? false, usage: usage, hearing: hearingStatus,
                isMicrophoneOpen: isMicrophoneOpen, heard: heard, step: run?.step, pauses: pauses, outcome: outcome,
                notice: notice, speechNotice: currentSpeechNotice(), voiceDoubt: inquiry?.voiceDoubt))
    }

    @discardableResult
    func show(_ text: String, from role: Message.Role) -> UUID {
        let entry = Entry(role: role, text: text)
        entries.append(entry)
        entries.removeFirst(max(0, entries.count - rules.maxEntries))
        if role == .assistant { lastAnswer = (text, clock.now()) }
        return entry.id
    }

    func add(_ more: Usage) {
        usage.inputTokens += more.inputTokens
        usage.outputTokens += more.outputTokens
        if let cost = more.costInUSD { usage.costInUSD = (usage.costInUSD ?? 0) + cost }
    }
}
