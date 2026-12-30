/// Everything that can change the app state.
public enum StateEvent: Sendable, Equatable {
    /// Speech began. A spoken answer waits until it is clear what it was.
    case speechStarted
    /// Speech began with the talk key held. Counts with the microphone switched off and during a call too.
    case heldSpeechStarted
    /// Speech ended without a request for Gallium.
    case speechIgnored
    /// A spoken or typed request was accepted. Replaces a running one.
    case requestAccepted
    /// The request became a task that acts in apps.
    case taskStarted
    /// An answer became audible.
    case answerStarted
    /// The spoken answer ended.
    case answerEnded
    /// The user spoke over the answer, so the rest of it is not spoken any more.
    case answerInterrupted
    /// The request is finished; an answer may still be playing.
    case finished
    /// The request failed.
    case failed(Problem)
    /// Done or error was shown long enough.
    case dismissed
    /// The user stopped everything.
    case stopped
    case paused(PauseReason)
    case resumed(PauseReason)
    case micOff(Bool)
    case voiceOff(Bool)
}

/// The single app state machine: a pure value, driven by events. Events that make no sense right now change nothing.
public struct StateMachine: Sendable, Equatable {
    private enum Activity: Equatable {
        case none, thinking, working, done
        case failed(Problem)
    }

    public private(set) var switches: Switches
    private var activity = Activity.none
    private var hearsSpeech = false
    private var isSpeaking = false
    private var pauses: Set<PauseReason> = []

    public init(switches: Switches = Switches()) {
        self.switches = switches
    }

    /// The state to show. Speech, in either direction, is shown over the task beneath it.
    public var state: AppState {
        if hearsSpeech { return .listening }
        if isSpeaking { return .speaking }
        if pauses.contains(.takeover) { return .paused }
        switch activity {
        case .thinking: return .thinking
        case .working: return .working
        case .done: return .done
        case .failed: return .error
        case .none: return pauses.isDisjoint(with: [.call, .dictation]) ? .idle : .paused
        }
    }

    /// The problem behind the error state.
    public var problem: Problem? {
        if case .failed(let problem) = activity { problem } else { nil }
    }

    /// Whether the microphone may be open without the talk key. It may during a dictation: hearing leaves out what is
    /// dictated, and what was said just before still counts.
    public var mayHear: Bool { !switches.micOff && !pauses.contains(.call) }

    /// Applies one event.
    public mutating func handle(_ event: StateEvent) {
        switch event {
        case .speechStarted:
            if mayHear { beginSpeech() }
        case .heldSpeechStarted:
            beginSpeech()
        case .speechIgnored:
            hearsSpeech = false
        case .requestAccepted:
            clearTurn()
            activity = .thinking
        case .taskStarted:
            if activity == .thinking { activity = .working }
        case .answerStarted:
            // The answer may become audible only after the model has finished.
            guard isBusy || activity == .done, !switches.voiceOff, !hearsSpeech else { return }
            isSpeaking = true
        case .answerEnded:
            isSpeaking = false
        case .answerInterrupted:
            // The answer is over; a running task goes on until the new request replaces it.
            if activity != .working { activity = .none }
            isSpeaking = false
        case .finished:
            guard isBusy else { return }
            activity = .done
            pauses.remove(.takeover)
        case .failed(let problem):
            clearTurn()
            activity = .failed(problem)
        case .dismissed:
            if !isBusy { activity = .none }
        case .stopped:
            clearTurn()
        case .paused(.takeover):
            if activity == .working { pauses.insert(.takeover) }
        case .paused(.call):
            pauses.insert(.call)
            hearsSpeech = false
        case .paused(.dictation):
            pauses.insert(.dictation)
        case .resumed(let reason):
            pauses.remove(reason)
        case .micOff(let isOff):
            switches.micOff = isOff
            if isOff { hearsSpeech = false }
        case .voiceOff(let isOff):
            switches.voiceOff = isOff
            if isOff { isSpeaking = false }
        }
    }

    private var isBusy: Bool { activity == .thinking || activity == .working }

    private mutating func beginSpeech() {
        if !isBusy, !isSpeaking { activity = .none }
        hearsSpeech = true
    }

    private mutating func clearTurn() {
        activity = .none
        hearsSpeech = false
        isSpeaking = false
        pauses.remove(.takeover)
    }
}
