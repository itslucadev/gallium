import Core
import Foundation
import Observation
import Session

/// The session as the views see it. Views send commands and show the snapshot; they keep no state of their own.
@MainActor
@Observable
public final class SessionModel {
    public private(set) var snapshot: SessionSnapshot
    /// Loudness for the orb: the microphone while listening, Gallium's voice while speaking.
    @ObservationIgnored public let level = OrbLevel()
    /// The user reads sentences aloud, so the level is that of the microphone whatever the session does.
    @ObservationIgnored var isTeaching = false { didSet { level.value = 0 } }
    /// What the user is typing.
    var draft = ""
    /// When the current confirmation appeared, for the countdown.
    private(set) var confirmationShown: Date?
    /// From when on a yes to the current confirmation counts. Nil until its whole target was on the screen.
    private(set) var agreeFrom: Date?
    /// The user typed a yes to the current confirmation, which does not count.
    private var wasYesTyped = false
    /// From when on a yes to the card about speech counts. Nil without such a card.
    private(set) var claimFrom: Date?
    /// Set while the pointer is over the answer, which then stays.
    var isReading = false { didSet { scheduleHiding() } }

    /// Why nothing happens although the user expects it. Goes away by itself.
    private(set) var hint: PillHint?

    private var hiddenAnswer: UUID?
    private var hiddenPlan: UUID?
    @ObservationIgnored private let session: any SessionController
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// The last press or release of the talk key; the next one waits for it.
    @ObservationIgnored private var talking: Task<Void, Never>?
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var hinting: Task<Void, Never>?
    @ObservationIgnored private var hasSnapshot = false
    /// The user switched the microphone on, and Gallium is still getting ready to hear.
    @ObservationIgnored private var isMicrophoneNew = false
    /// Whether speech was noticed since the talk key went down.
    @ObservationIgnored private var hasHeard = false
    /// How long a hint stays, and how long speech may take to be noticed after the talk key went up.
    @ObservationIgnored private let hintTimes: (stays: Duration, waits: Duration)
    /// How long a spoken answer can still be read afterwards. With the voice off it stays until it is closed.
    @ObservationIgnored private let readingTime: Duration
    /// Keeps the orb moving while Gallium speaks and nobody measures how loud.
    @ObservationIgnored private let levelOfUnmeasuredVoice: Float
    /// The time for a yes. Tests set it.
    @ObservationIgnored private let now: () -> Date

    /// - Parameters:
    ///   - microphoneLevels: `ListeningControl.levels()`
    ///   - voiceLevels: Loudness of Gallium's voice. Without it the orb moves by itself while speaking.
    public convenience init(
        session: any SessionController, microphoneLevels: AsyncStream<Float>? = nil,
        voiceLevels: AsyncStream<Float>? = nil, readingTime: Duration = .seconds(20)
    ) {
        self.init(
            session: session, microphoneLevels: microphoneLevels, voiceLevels: voiceLevels, readingTime: readingTime,
            hintTimes: Self.usualHintTimes)
    }

    init(
        session: any SessionController, microphoneLevels: AsyncStream<Float>? = nil,
        voiceLevels: AsyncStream<Float>? = nil, readingTime: Duration = .seconds(20),
        hintTimes: (stays: Duration, waits: Duration), now: @escaping () -> Date = { Date() }
    ) {
        self.session = session
        self.now = now
        self.readingTime = readingTime
        self.hintTimes = hintTimes
        levelOfUnmeasuredVoice = voiceLevels == nil ? 0.45 : 0
        snapshot = SessionSnapshot()
        tasks.append(
            Task { [weak self] in
                for await snapshot in session.snapshots() { self?.show(snapshot) }
            })
        follow(microphoneLevels, in: .listening)
        follow(voiceLevels, in: .speaking)
    }

    /// For previews and pictures: shows one moment.
    init(picture snapshot: SessionSnapshot, level: Float = 0.5, confirmationShown: Date? = nil) {
        session = FakeSessionController(snapshot: snapshot)
        readingTime = .seconds(20)
        now = { Date() }
        hintTimes = Self.usualHintTimes
        levelOfUnmeasuredVoice = 0
        self.snapshot = snapshot
        self.confirmationShown = confirmationShown
        self.level.value = level
    }

    isolated deinit {
        for task in tasks { task.cancel() }
        hiding?.cancel()
        hinting?.cancel()
    }

    /// A yes to a card is not sent from here, see `agree` and `claim`.
    public func send(_ command: SessionCommand) {
        switch command {
        case .confirm(_, true), .claimSpeech: break
        case .submit(let text): submit(text)
        case .talk:
            prepareHint(for: command)
            // A release that overtakes its press would leave the microphone open.
            talking = Task { [session, talking] in
                await talking?.value
                await session.send(command)
            }
        default:
            prepareHint(for: command)
            deliver([command])
        }
    }

    private func deliver(_ commands: [SessionCommand]) {
        let session = session
        Task { for command in commands { await session.send(command) } }
    }

    /// Sends what was typed. False if nothing was sent.
    @discardableResult
    func submitDraft() -> Bool {
        let request = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return false }
        draft = ""
        return submit(request)
    }

    @discardableResult
    private func submit(_ text: String) -> Bool {
        guard let confirmation = snapshot.confirmation else {
            deliver([.submit(text)])
            return true
        }
        switch TypedAnswer(text) {
        case .yes:
            wasYesTyped = true
            settleAgain()
            return false
        case .no: deliver([.confirm(confirmation.id, false)])
        case .stop: deliver([.stop])
        // No first, so that whatever the text says can never be taken for a yes.
        case .correction: deliver([.confirm(confirmation.id, false), .submit(text)])
        }
        return true
    }

    // MARK: Yes to a confirmation

    /// What appears under the pointer needs a moment before a press can be meant for it.
    static let settlingTime: TimeInterval = 0.6

    var wasYesIgnored: Bool { snapshot.wasYesIgnored || wasYesTyped }
    /// What was wrong with the voice of the yes. A typed one has none.
    var yesDoubt: VoiceDoubt? { wasYesTyped ? nil : snapshot.voiceDoubt }

    /// The whole target of this confirmation was on the screen.
    func sawTarget(of id: UUID) {
        guard snapshot.confirmation?.id == id, agreeFrom == nil else { return }
        agreeFrom = now() + Self.settlingTime
    }

    /// The only way to a yes. The caller has made sure that the user's own hand pressed something.
    func agree(to id: UUID) {
        guard snapshot.confirmation?.id == id, let agreeFrom, now() >= agreeFrom else { return }
        self.agreeFrom = .distantFuture
        deliver([.confirm(id, true)])
    }

    /// Takes the speech that the card asks about as a request. As with `agree`, the caller has made sure that it was the
    /// user's own hand.
    func claim(_ id: UUID) {
        guard snapshot.speechNotice?.id == id, let claimFrom, now() >= claimFrom else { return }
        self.claimFrom = .distantFuture
        deliver([.claimSpeech(id)])
    }

    /// The card changes its height, so its buttons move.
    private func settleAgain() {
        if let agreeFrom { self.agreeFrom = max(agreeFrom, now() + Self.settlingTime) }
    }

    // MARK: The latest exchange

    var latestRequest: String? { snapshot.entries.last { $0.role == .user }?.text }

    /// Everything Gallium said since the last request.
    var latestAnswer: String? {
        let answers = snapshot.entries.reversed().prefix { $0.role == .assistant }.map(\.text)
            .filter { !$0.allSatisfy(\.isWhitespace) }
        return answers.isEmpty ? nil : answers.reversed().joined(separator: "\n\n")
    }

    /// Whether the answer card is up.
    var showsAnswer: Bool {
        guard latestAnswer != nil, let last = snapshot.entries.last else { return false }
        return hiddenAnswer != last.id
    }

    func closeAnswer() {
        hiddenAnswer = snapshot.entries.last?.id
        isReading = false
        if snapshot.outcome != nil { send(.dismiss) }
    }

    // MARK: The plan

    /// Nil as long as there is nothing to see.
    var plan: TaskPlan? { snapshot.plan.flatMap { $0.id == hiddenPlan ? nil : $0 } }

    /// It stays away until another request makes one.
    func closePlan() { hiddenPlan = snapshot.plan?.id }

    // MARK: Hints

    static let usualHintTimes = (stays: Duration.seconds(6), waits: Duration.seconds(1))

    private func prepareHint(for command: SessionCommand) {
        switch command {
        case .micOff(let isOff):
            isMicrophoneNew = !isOff
            show(hint: nil)
        case .talk(true):
            hasHeard = false
            show(hint: snapshot.switches.micOff ? PillHint(missing: snapshot.hearing) : nil)
        case .talk(false):
            guard !snapshot.switches.micOff || snapshot.hearing == .ready else { return }
            show(hint: .nothingHeard, after: hintTimes.waits)
        default: break
        }
    }

    private func show(hint new: PillHint?, after wait: Duration = .zero) {
        hinting?.cancel()
        hint = nil
        guard let new else { return }
        hinting = Task { [weak self, hintTimes] in
            // Cancelled may also mean: after the sleep, but before this goes on.
            guard (try? await Task.sleep(for: wait)) != nil, !Task.isCancelled else { return }
            guard let self, new != .nothingHeard || !hasHeard && snapshot.state == .idle else { return }
            hint = new
            guard (try? await Task.sleep(for: hintTimes.stays)) != nil, !Task.isCancelled else { return }
            hint = nil
        }
    }

    private func updateHint() {
        if snapshot.state != .idle || snapshot.heard != nil {
            hasHeard = true
            if hint != nil { show(hint: nil) }
        }
        if hint == .gettingReady, snapshot.hearing == .ready { show(hint: nil) }
        // Nobody remembers for days that they switched it off.
        if !hasSnapshot, snapshot.switches.micOff { show(hint: .microphoneOff) }
        hasSnapshot = true
        if isMicrophoneNew, !snapshot.switches.micOff, snapshot.hearing == .ready {
            isMicrophoneNew = false
            show(hint: .microphoneOn)
        }
    }

    // MARK: Following

    private func show(_ new: SessionSnapshot) {
        if new.confirmation != snapshot.confirmation {
            confirmationShown = new.confirmation == nil ? nil : Date()
            agreeFrom = nil
            wasYesTyped = false
        } else if new.wasYesIgnored != snapshot.wasYesIgnored || new.voiceDoubt != snapshot.voiceDoubt {
            wasYesTyped = false
            settleAgain()
        }
        if new.speechNotice != snapshot.speechNotice {
            claimFrom = new.speechNotice.map { _ in now() + Self.settlingTime }
        }
        if new.state != snapshot.state, !isTeaching {
            level.value = new.state == .speaking ? levelOfUnmeasuredVoice : 0
        }
        snapshot = new
        updateHint()
        scheduleHiding()
    }

    private func scheduleHiding() {
        hiding?.cancel()
        guard snapshot.state == .idle, !isReading else { return }
        // Without the voice the answer was only written, so the user closes it.
        let answer = showsAnswer && !snapshot.switches.voiceOff ? snapshot.entries.last?.id : nil
        let finishedPlan = plan.flatMap { $0.isDone ? $0.id : nil }
        guard answer != nil || finishedPlan != nil else { return }
        hiding = Task { [weak self, readingTime] in
            guard (try? await Task.sleep(for: readingTime)) != nil else { return }
            if let answer { self?.hiddenAnswer = answer }
            if let finishedPlan { self?.hiddenPlan = finishedPlan }
        }
    }

    private func follow(_ levels: AsyncStream<Float>?, in state: AppState) {
        guard let levels else { return }
        tasks.append(
            Task { [weak self] in
                for await level in levels {
                    guard let self else { return }
                    if snapshot.state == state || isTeaching && state == .listening { self.level.value = level }
                }
            })
    }
}
