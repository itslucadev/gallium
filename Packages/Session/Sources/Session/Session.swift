import Core
import Foundation

/// One line of the conversation as the user sees it.
public struct Entry: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let role: Message.Role
    /// Grows while an answer streams in.
    public var text: String

    public init(id: UUID = UUID(), role: Message.Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

/// What Gallium is going to do, ticked off step by step.
public struct TaskPlan: Sendable, Equatable, Identifiable {
    /// The same while one request is worked on.
    public let id: UUID
    public let steps: [PlanStep]

    public init(id: UUID = UUID(), steps: [PlanStep]) {
        self.id = id
        self.steps = steps
    }

    public var isDone: Bool { steps.allSatisfy(\.isDone) }
}

/// Whether Gallium can hear, beside the state.
public enum HearingStatus: Sendable, Equatable {
    /// Hearing has not begun.
    case off
    case starting
    /// Speech models are downloading, from 0 to 1.
    case preparing(progress: Double)
    /// Gallium can hear: the microphone is open, or opens with the talk key.
    case ready
    case noMicrophone
    /// Hearing does not work; typed requests do. `micOff(false)` tries again, and so does the talk key while the
    /// microphone is switched off.
    case failed(Problem)
}

/// How the last request ended. Nil in the snapshot while one is running or after it failed with a problem.
public enum RequestOutcome: String, Sendable, CaseIterable {
    /// Answered, nothing was changed.
    case answered
    /// Something was done and its effect was seen.
    case done
    /// Something was done, but nobody could see whether it worked. The user should look.
    case unconfirmed
    /// The last step was refused by the user or the safety gate, or did not work.
    case notDone
    /// The user stopped it.
    case stopped
}

/// Everything the UI shows, at one moment.
public struct SessionSnapshot: Sendable, Equatable {
    public var state: AppState
    public var switches: Switches
    /// Set in the error state.
    public var problem: Problem?
    public var entries: [Entry]
    /// The checklist of the latest task that has one.
    public var plan: TaskPlan?
    /// Set while Gallium waits for a yes or no.
    public var confirmation: Confirmation?
    /// Set while Gallium waits for an answer to its question; the next request answers it.
    public var question: String?
    /// Until when the confirmation waits; after that it counts as no.
    public var answerBy: Date?
    /// Someone said yes, but it did not count: typed, while Gallium spoke, before anyone could read the question, or
    /// in a voice that is not confirmed. A click counts, or a yes with the talk key held.
    public var wasYesIgnored: Bool
    /// Someone spoke while the question was open, but the voice is not confirmed and the decision model could not say
    /// whether Gallium was meant. Typing counts, or an answer with the talk key held.
    public var wasAnswerIgnored: Bool
    /// What was wrong with the voice, if that is why the yes or answer did not count.
    public var voiceDoubt: VoiceDoubt?
    /// Sum over the session.
    public var usage: Usage
    public var hearing: HearingStatus
    /// Whether the microphone is really in use right now.
    public var isMicrophoneOpen: Bool
    /// What is being said right now, not yet accepted as a request.
    public var heard: String?
    /// The latest action of the running task.
    public var step: ToolCall?
    /// Why Gallium pauses by itself. A call or a dictation pauses only listening, so the state can be another
    /// one.
    public var pauses: Set<PauseReason>
    public var outcome: RequestOutcome?
    /// Something the user should know although the request goes on, for example a rejected key. Shown until dismissed.
    public var notice: Problem?
    /// A card about speech that was not taken. Only while nothing else is going on.
    public var speechNotice: SpeechNotice?

    public init(
        state: AppState = .idle, switches: Switches = Switches(), problem: Problem? = nil, entries: [Entry] = [],
        plan: TaskPlan? = nil,
        confirmation: Confirmation? = nil, question: String? = nil, answerBy: Date? = nil,
        wasYesIgnored: Bool = false, wasAnswerIgnored: Bool = false, usage: Usage = Usage(),
        hearing: HearingStatus = .off,
        isMicrophoneOpen: Bool = false, heard: String? = nil, step: ToolCall? = nil, pauses: Set<PauseReason> = [],
        outcome: RequestOutcome? = nil, notice: Problem? = nil, speechNotice: SpeechNotice? = nil,
        voiceDoubt: VoiceDoubt? = nil
    ) {
        self.state = state
        self.switches = switches
        self.problem = problem
        self.entries = entries
        self.plan = plan
        self.confirmation = confirmation
        self.question = question
        self.answerBy = answerBy
        self.wasYesIgnored = wasYesIgnored
        self.wasAnswerIgnored = wasAnswerIgnored
        self.usage = usage
        self.hearing = hearing
        self.isMicrophoneOpen = isMicrophoneOpen
        self.heard = heard
        self.step = step
        self.pauses = pauses
        self.outcome = outcome
        self.notice = notice
        self.speechNotice = speechNotice
        self.voiceDoubt = voiceDoubt
    }
}

public enum SessionCommand: Sendable, Equatable {
    /// A typed request; works with the mic off too.
    case submit(String)
    /// Off releases the microphone; then only the held talk key opens it.
    case micOff(Bool)
    case voiceOff(Bool)
    /// Yes or no to the confirmation with this id.
    case confirm(UUID, Bool)
    /// Continue after the user took over the mouse.
    case resume
    /// The emergency brake: stops task and voice at once.
    case stop
    /// Forget the context and start a new conversation.
    case startOver
    /// The talk hotkey went down or up. What is said meanwhile is meant for Gallium.
    case talk(Bool)
    /// Listen although a call is running, until it ends.
    case listenDuringCall
    /// Try the request that failed once more.
    case retry
    /// Close the notice and the finished or failed request.
    case dismiss
    /// Take the speech that the card with this id asks about as a request. Send it only for the user's own click.
    case claimSpeech(UUID)
    /// Close the card about speech with this id. What was said is forgotten at once.
    case closeSpeechNotice(UUID)
}

/// Owns the conversation and the single app state.
public protocol SessionController: Sendable {
    /// The current snapshot first, then every change. Each caller gets its own stream.
    func snapshots() -> AsyncStream<SessionSnapshot>
    func send(_ command: SessionCommand) async
}
