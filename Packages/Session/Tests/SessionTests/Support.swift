import Core
import Decider
import Foundation
import Hearing
import Models
import Pilot
import Session
import Store
import Synchronization
import Testing
import Voice

@testable import SessionLive

/// Testing has a type of the same name.
typealias Confirmation = Core.Confirmation

/// Waits for something other tasks will do. The limit only ends a test that would hang; nothing waits for it.
func until(
    _ what: String = "condition", sourceLocation: SourceLocation = #_sourceLocation, _ isTrue: () -> Bool
) async {
    let giveUp = ContinuousClock.now + .seconds(8)
    while !isTrue() {
        guard ContinuousClock.now < giveUp else {
            Issue.record("never happened: \(what)", sourceLocation: sourceLocation)
            return
        }
        await Task.yield()
    }
}

/// Time that moves only by hand.
final class TestClock: Sendable {
    private struct Sleeper {
        let duration: Duration
        let deadline: ContinuousClock.Instant
        let continuation: CheckedContinuation<Void, any Error>
    }
    private struct State {
        var now = ContinuousClock.now
        var sleepers: [UUID: Sleeper] = [:]
    }

    private let state = Mutex(State())

    var session: SessionClock {
        SessionClock(
            now: { self.state.withLock { $0.now } }, sleep: { try await self.sleep($0) },
            date: { Date(timeIntervalSince1970: 0) })
    }
    var now: ContinuousClock.Instant { state.withLock { $0.now } }

    func isSleeping(_ duration: Duration) -> Bool {
        state.withLock { $0.sleepers.values.contains { $0.duration == duration } }
    }

    func advance(_ duration: Duration) {
        let due = state.withLock { state in
            state.now += duration
            let due = state.sleepers.filter { $0.value.deadline <= state.now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values.map(\.continuation)
        }
        for continuation in due { continuation.resume() }
    }

    /// Advances once somebody waits for exactly this long.
    func finish(_ duration: Duration, sourceLocation: SourceLocation = #_sourceLocation) async {
        await until("sleeping \(duration)", sourceLocation: sourceLocation) { isSleeping(duration) }
        advance(duration)
    }

    private func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isCancelled = state.withLock { state in
                    if Task.isCancelled { return true }
                    state.sleepers[id] = Sleeper(
                        duration: duration, deadline: state.now + duration, continuation: continuation)
                    return false
                }
                if isCancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            state.withLock { $0.sleepers.removeValue(forKey: id) }?.continuation.resume(throwing: CancellationError())
        }
    }
}

final class TestDecider: DecisionModel {
    private struct State {
        var decide: @Sendable (DecisionRequest) async -> Decision = { .undecided($0.origin) }
        var firstStep: @Sendable (String) -> FirstStep? = { _ in nil }
        var worked: [Bool?] = []
        var requests: [DecisionRequest] = []
        var checks = 0
        var preparations = 0
        var screens: [ScreenView] = []
    }
    private let state = Mutex(State())

    var requests: [DecisionRequest] { state.withLock { $0.requests } }
    var checks: Int { state.withLock { $0.checks } }
    /// What it was told to read in advance.
    var screens: [ScreenView] { state.withLock { $0.screens } }
    var preparations: Int { state.withLock { $0.preparations } }

    func answer(_ decide: @escaping @Sendable (DecisionRequest) async -> Decision) {
        state.withLock { $0.decide = decide }
    }
    func answer(_ route: Decision.Route) { answer { _ in Decision(route, source: .model) } }
    func findFirstStep(_ find: @escaping @Sendable (String) -> FirstStep?) { state.withLock { $0.firstStep = find } }
    func firstStep(of text: String) async -> FirstStep? { state.withLock { $0.firstStep }(text) }
    /// Results of the next checks; nil fails. Afterwards every action worked.
    func check(_ results: Bool?...) { state.withLock { $0.worked = results } }

    func prepare(for screen: ScreenView) async { state.withLock { $0.screens.append(screen) } }
    func prepare() async { state.withLock { $0.preparations += 1 } }
    func decide(_ request: DecisionRequest) async throws(CancellationError) -> Decision {
        let decide = state.withLock { state in
            state.requests.append(request)
            return state.decide
        }
        return await decide(request)
    }
    func didWork(_ call: ToolCall, before: ScreenView, after: ScreenView) async throws -> Judgement<Bool> {
        let result: Bool? = state.withLock { state in
            state.checks += 1
            return state.worked.isEmpty ? true : state.worked.removeFirst()
        }
        guard let result else { throw Problem.unavailable(service: "test") }
        return Judgement(result, confidence: 1)
    }
    func isAddressed(_: String, context: [Message]) async throws -> Judgement<Bool> { throw Problem.offline }
    func kind(of: String, context: [Message]) async throws -> Judgement<RequestKind> { throw Problem.offline }
    func directAction(for: String, on: ScreenView) async throws -> Judgement<ToolCall?> { throw Problem.offline }
    func locate(_: String, on: ScreenView) async throws -> Judgement<ScreenTarget?> { throw Problem.offline }
    func risk(of: ToolCall, on: ScreenView) async throws -> Judgement<Confirmation.Kind?> { throw Problem.offline }
}

/// Pilot whose runs are played by the test.
final class TestPilot: TaskPilot {
    struct Run: Sendable {
        let turn: Turn
        let route: ModelRoute
        let caution: Caution
        let trust: Trust
        let scope: UUID?
        let clearance: Clearance
        fileprivate let events: AsyncThrowingStream<PilotEvent, any Error>.Continuation
        fileprivate let ended: Flag
        fileprivate let onEnd: @Sendable (TaskEnd) -> Void

        var isCancelled: Bool { ended.isSet }
        func send(_ events: PilotEvent...) { for event in events { self.events.yield(event) } }
        /// Without saying how the task ended, or with the error as the result.
        func finish(_ problem: (any Error)? = nil) { events.finish(throwing: problem) }
        func finish(as end: TaskEnd) {
            onEnd(end)
            events.finish()
        }
        /// Everything the main model reads in the last message.
        var lastMessage: String { turn.messages.last.map(text) ?? "" }
    }
    final class Flag: Sendable {
        private let value = Mutex(false)
        var isSet: Bool { value.withLock { $0 } }
        func set() { value.withLock { $0 = true } }
    }
    struct Call: Equatable {
        let call: ToolCall
        let caution: Caution
    }
    private struct Tools: Toolbox {
        let pilot: TestPilot
        let caution: Caution
        let trust: Trust
        let clearance: Clearance
        /// Like the real one: looking is free, everything else waits until it is clear.
        func run(_ call: ToolCall) async -> ToolResult {
            if call != .look, await !clearance(.act) { return ToolResult(.failed) }
            return await pilot.perform(call, caution, trust)
        }
    }
    private struct State {
        var runs: [Run] = []
        var calls: [Call] = []
        var trusts: [Trust] = []
        var resumes = 0
        var prepared: [UUID] = []
        var perform: @Sendable (ToolCall) async -> ToolResult = { _ in ToolResult(.done, screen: mail) }
    }
    private let state = Mutex(State())

    var runs: [Run] { state.withLock { $0.runs } }
    /// Without the looks.
    var actions: [Call] { state.withLock { $0.calls.filter { $0.call != .look } } }
    /// One for each action.
    var trusts: [Trust] { state.withLock { $0.trusts } }
    var looks: Int { state.withLock { $0.calls.count { $0.call == .look } } }
    /// The conversations that the main model was got ready for.
    var prepared: [UUID] { state.withLock { $0.prepared } }
    func prepare(conversation: UUID, instructions: String, on route: ModelRoute, model: String?) async {
        state.withLock { $0.prepared.append(conversation) }
    }
    var resumes: Int { state.withLock { $0.resumes } }
    func resume() { state.withLock { $0.resumes += 1 } }
    func onCall(_ perform: @escaping @Sendable (ToolCall) async -> ToolResult) {
        state.withLock { $0.perform = perform }
    }

    func tools(_ caution: Caution, for request: String, trust: Trust, clearance: Clearance) -> any Toolbox {
        Tools(pilot: self, caution: caution, trust: trust, clearance: clearance)
    }
    func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, trust: Trust, clearance: Clearance,
        onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<PilotEvent, any Error>.makeStream()
        let ended = Flag()
        continuation.onTermination = { if case .cancelled = $0 { ended.set() } }
        let run = Run(
            turn: turn, route: route, caution: caution, trust: trust, scope: RunScope.run,
            clearance: clearance, events: continuation, ended: ended, onEnd: onEnd)
        state.withLock { $0.runs.append(run) }
        return stream
    }

    private func perform(_ call: ToolCall, _ caution: Caution, _ trust: Trust) async -> ToolResult {
        let perform = state.withLock { state in
            if call != .look { state.trusts.append(trust) }
            state.calls.append(Call(call: call, caution: caution))
            return state.perform
        }
        return await perform(call)
    }
}

/// Voice whose progress the test decides.
final class TestVoice: SpeechOutput {
    final class Spoken: Sendable {
        private let received = Mutex((text: "", isComplete: false))
        fileprivate let events: AsyncThrowingStream<SpeechEvent, any Error>.Continuation
        let language: Locale.Language?

        fileprivate init(
            _ events: AsyncThrowingStream<SpeechEvent, any Error>.Continuation, _ language: Locale.Language?
        ) {
            self.events = events
            self.language = language
        }
        var text: String { received.withLock { $0.text } }
        var isComplete: Bool { received.withLock { $0.isComplete } }
        fileprivate func receive(_ piece: String?) {
            received.withLock { if let piece { $0.text += piece } else { $0.isComplete = true } }
        }
        func send(_ event: SpeechEvent) { events.yield(event) }
        func finish(_ problem: Problem? = nil) { events.finish(throwing: problem) }
    }
    private let state = Mutex((spoken: [Spoken](), stops: 0, isHeld: false))

    var spoken: [Spoken] { state.withLock { $0.spoken } }
    var stops: Int { state.withLock { $0.stops } }
    var isHeld: Bool { state.withLock { $0.isHeld } }
    func hold(_ isHeld: Bool) { state.withLock { $0.isHeld = isHeld } }

    func speak(
        _ text: AsyncStream<String>, language: Locale.Language?
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
        let spoken = Spoken(continuation, language)
        state.withLock { $0.spoken.append(spoken) }
        Task {
            for await piece in text { spoken.receive(piece) }
            spoken.receive(nil)
        }
        return stream
    }
    func stop() async {
        let last = state.withLock { state in
            state.stops += 1
            return state.spoken.last
        }
        last?.finish()
    }
}

let archive = ScreenElement(id: "e1", role: "AXButton", label: "Archive", frame: .zero)
let mail = ScreenView(frontApp: "com.apple.mail", windowTitle: "Inbox", elements: [archive])
let english = Locale.Language(identifier: "en")
let german = Locale.Language(identifier: "de")
let openNotes = ToolCall.openApp("com.apple.Notes")

func text(_ message: Message) -> String {
    message.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
}

/// A session with everything around it replaced.
final class World: Sendable {
    let hearing = TestHearing()
    let brakes = AsyncStream<Void>.makeStream()
    let decider = TestDecider()
    let pilot = TestPilot()
    let voice = TestVoice()
    let settings: FakeSettingsStore
    let contact = SessionContact()
    let clock = TestClock()
    let rules = SessionRules()
    let session: LiveSession
    private let seen: Mutex<[SessionSnapshot]>
    private let watcher: Mutex<Task<Void, Never>?>
    private let marks = Mutex(0)

    init(voiceOff: Bool = true, micOff: Bool = false) async {
        var stored = AppSettings()
        stored.switches = Switches(micOff: micOff, voiceOff: voiceOff)
        settings = FakeSettingsStore(stored)
        let box = ModelBox()
        session = LiveSession(
            SessionParts(
                hearing: hearing, decider: decider, pilot: pilot, voice: voice, settings: settings, contact: contact,
                emergencyStops: { [brakes] in brakes.stream },
                mainModel: {
                    if let problem = box.problem { throw problem }
                    return MainModel(route: .agent(box.agent), name: "test")
                }),
            clock: clock.session, rules: rules, phrases: Phrases(),
            measure: { _ in })
        modelBox = box
        let first = SessionSnapshot()
        seen = Mutex([first])
        watcher = Mutex(nil)
        let snapshots = session.snapshots()
        let task = Task { [weak self] in
            for await snapshot in snapshots { self?.seen.withLock { $0.append(snapshot) } }
        }
        watcher.withLock { $0 = task }
        await session.start()
    }

    deinit { watcher.withLock { $0?.cancel() } }

    final class ModelBox: Sendable {
        private let state = Mutex<(problem: Problem?, agent: FakeInstalledAgent)>((nil, FakeInstalledAgent(answer: "")))
        var problem: Problem? {
            get { state.withLock { $0.problem } }
            set { state.withLock { $0.problem = newValue } }
        }
        var agent: FakeInstalledAgent {
            get { state.withLock { $0.agent } }
            set { state.withLock { $0.agent = newValue } }
        }
    }
    let modelBox: ModelBox

    var now: SessionSnapshot { session.broadcast.current }
    /// Whether an observer ever saw this, up to now.
    func showed(_ isTrue: (SessionSnapshot) -> Bool) async -> Bool {
        await until("observer is up to date") { seen.withLock { $0.last } == now }
        return seen.withLock { $0.contains(where: isTrue) }
    }
    var lines: [String] { now.entries.map(\.text) }

    func shows(
        _ what: String = "snapshot", sourceLocation: SourceLocation = #_sourceLocation,
        _ isTrue: (SessionSnapshot) -> Bool
    ) async {
        await until(what, sourceLocation: sourceLocation) { isTrue(now) }
    }
    func shows(_ state: AppState, sourceLocation: SourceLocation = #_sourceLocation) async {
        await shows("state \(state)", sourceLocation: sourceLocation) { $0.state == state }
    }

    /// The run with this number, once it has begun.
    func run(_ number: Int, sourceLocation: SourceLocation = #_sourceLocation) async -> TestPilot.Run {
        await until("run \(number)", sourceLocation: sourceLocation) { pilot.runs.count >= number }
        return pilot.runs[number - 1]
    }
    func spoken(_ number: Int, sourceLocation: SourceLocation = #_sourceLocation) async -> TestVoice.Spoken {
        await until("spoken \(number)", sourceLocation: sourceLocation) { voice.spoken.count >= number }
        return voice.spoken[number - 1]
    }

    func type(_ text: String) async { await session.send(.submit(text)) }

    /// Speaks with everything that hearing measures.
    func say(_ text: String, began: ContinuousClock.Instant, voice: VoiceMatch) async {
        hearing.send(.speechStarted)
        hearing.send(.utterance(Utterance(text: text, isFinal: true, began: began, voice: voice)))
        await heardEverything()
    }
    /// Speaks and returns when the session has taken note of it.
    func say(_ text: String, in language: Locale.Language? = english) async {
        hearing.send(.speechStarted)
        await says(text, in: language)
    }
    /// The end of speech that began before.
    func says(_ text: String, in language: Locale.Language? = english) async {
        hearing.send(.utterance(Utterance(text: text, language: language, isFinal: true)))
        await heardEverything()
    }
    /// Returns when all hearing events so far are handled.
    func heardEverything() async {
        let mark = marks.withLock { mark in
            mark += 1
            return Double(mark) / 1_000
        }
        hearing.send(.preparing(progress: mark))
        await shows("hearing mark") { $0.hearing == .preparing(progress: mark) }
    }
    /// Lets everything that is ready to run do so. For checks that nothing happens.
    func settle() async {
        for _ in 0..<300 { await Task.yield() }
        await session.publish()
    }

    /// A task that is running in the pilot.
    func startTask(_ text: String = "write a mail to Anna") async -> TestPilot.Run {
        decider.answer(.mainModel)
        let number = pilot.runs.count + 1
        await type(text)
        let run = await run(number)
        run.send(.acted(openNotes, ToolResult(.done, screen: mail)))
        await shows(.working)
        await shows { $0.step == openNotes }
        return run
    }

    /// Asks for consent like the safety gate would, and returns when the question can be answered.
    func startConfirmation(
        _ kind: Confirmation.Kind = .send, isAnswerable: Bool = true
    ) async -> (id: UUID, reply: Task<Bool, Never>) {
        let confirmation = Confirmation(kind: kind, target: "Senden", app: "com.apple.mail")
        let reply = Task { await contact.confirm(confirmation) }
        await shows("confirmation") { $0.confirmation == confirmation }
        if isAnswerable { clock.advance(rules.reactionTime) }
        return (confirmation.id, reply)
    }
}

enum FakeSettings {
    static var withVoiceOff: FakeSettingsStore {
        var settings = AppSettings()
        settings.switches.voiceOff = true
        return FakeSettingsStore(settings)
    }
}

/// Delivers what the test sends and records what it is told.
final class TestHearing: ListeningControl {
    private let source = FakeUtteranceSource()
    private let state = Mutex(
        (
            listening: ListeningSnapshot(), observers: [AsyncStream<ListeningSnapshot>.Continuation](),
            told: [String](),
            isOff: false, isKeyDown: false
        ))

    /// Whether the microphone may be open.
    var isListening: Bool { source.isListening && state.withLock { !$0.isOff || $0.isKeyDown } }
    /// Whether it could be opened with the key.
    var isReady: Bool { source.isListening }
    var told: [String] { state.withLock { $0.told } }
    func send(_ event: HearingEvent) { source.send(event) }
    func change(_ change: (inout ListeningSnapshot) -> Void) {
        let (listening, observers) = state.withLock { state in
            change(&state.listening)
            return (state.listening, state.observers)
        }
        for observer in observers { observer.yield(listening) }
    }

    func start() -> AsyncThrowingStream<HearingEvent, any Error> { source.start() }
    func stop() async {
        await source.stop()
        state.withLock { $0.isKeyDown = false }
    }
    func snapshots() -> AsyncStream<ListeningSnapshot> {
        let (stream, continuation) = AsyncStream<ListeningSnapshot>.makeStream()
        state.withLock { state in
            continuation.yield(state.listening)
            state.observers.append(continuation)
        }
        return stream
    }
    func levels() -> AsyncStream<Float> { AsyncStream { $0.finish() } }
    func setMode(_ mode: ListeningMode) async {}
    func setMicrophone(isOff: Bool) async {
        state.withLock { state in
            state.isOff = isOff
            if isOff { state.isKeyDown = false }
        }
    }
    func talk(_ isDown: Bool) async {
        state.withLock { state in
            state.isKeyDown = isDown
            state.told.append(isDown ? "talk" : "talk ended")
        }
    }
    func ownVoice(isAudible: Bool) async { state.withLock { $0.told.append(isAudible ? "audible" : "silent") } }
    func listenDuringCall() async { change { $0.pause = nil } }
}

/// Hearing without permission.
final class BrokenHearing: ListeningControl {
    private let count = Mutex(0)
    var starts: Int { count.withLock { $0 } }

    func start() -> AsyncThrowingStream<HearingEvent, any Error> {
        count.withLock { $0 += 1 }
        return AsyncThrowingStream { $0.finish(throwing: Problem.permissionMissing(.microphone)) }
    }
    func stop() async {}
    func snapshots() -> AsyncStream<ListeningSnapshot> { AsyncStream { $0.finish() } }
    func levels() -> AsyncStream<Float> { AsyncStream { $0.finish() } }
    func setMode(_ mode: ListeningMode) async {}
    func setMicrophone(isOff: Bool) async {}
    func talk(_ isDown: Bool) async {}
    func ownVoice(isAudible: Bool) async {}
    func listenDuringCall() async {}
}
