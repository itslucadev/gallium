import Core
import Decider
import Foundation
import Hearing
import LocalModel
import Models
import Pilot
import Session
import SessionLive
import Store
import Synchronization
import Testing
import UI
import Voice

/// Waits for something other tasks will do. The limit only ends a test that would hang.
@MainActor
func until(
    _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ isTrue: @MainActor () -> Bool
) async {
    let giveUp = ContinuousClock.now + .seconds(8)
    while !isTrue() {
        guard ContinuousClock.now < giveUp else {
            Issue.record("never happened: \(what)", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

/// A key press that needs a yes, in every test.
let sending = ToolCall.press("cmd+return")

/// Runs the chosen route like the real pilot, but acts on nothing: it only notes what it would have done.
final class NotingPilot: TaskPilot {
    private struct Tools: Toolbox {
        let pilot: NotingPilot
        let trust: Trust
        func run(_ call: ToolCall) async -> ToolResult {
            guard call != .look else { return ToolResult(.done, screen: ScreenView()) }
            pilot.trusted.withLock { $0.append(trust) }
            if call == sending {
                let question = Core.Confirmation(kind: .send, target: "Send")
                guard await pilot.contact.confirm(question), !Task.isCancelled else { return ToolResult(.refused) }
            }
            pilot.done.withLock { $0.append(call) }
            return ToolResult(.done)
        }
    }

    private let contact: SessionContact
    private let done = Mutex<[ToolCall]>([])
    /// The trust of every action it was asked for.
    private let trusted = Mutex<[Trust]>([])
    private let resumed = Mutex(0)
    private let current = Mutex<AsyncThrowingStream<PilotEvent, any Error>.Continuation?>(nil)
    private let brake = AsyncStream<Void>.makeStream()

    init(contact: SessionContact) { self.contact = contact }

    var actions: [ToolCall] { done.withLock { $0 } }
    var trusts: [Trust] { trusted.withLock { $0 } }
    var resumes: Int { resumed.withLock { $0 } }
    var isRunning: Bool { current.withLock { $0 != nil } }
    /// The user takes the mouse.
    func pause() { current.withLock { _ = $0?.yield(.paused) } }
    func pressEscapeTwice() { brake.continuation.yield() }
    @Sendable func emergencyStops() -> AsyncStream<Void> { brake.stream }

    func tools(_ caution: Caution, for request: String, trust: Trust, clearance: Clearance) -> any Toolbox {
        Tools(pilot: self, trust: trust)
    }
    func resume() { resumed.withLock { $0 += 1 } }

    func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, trust: Trust, clearance: Clearance,
        onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        let tools = Tools(pilot: self, trust: trust)
        return AsyncThrowingStream { continuation in
            current.withLock { $0 = continuation }
            let task = Task {
                let before = actions.count
                do {
                    switch route {
                    case .agent(let agent):
                        for try await case .text(let text) in agent.run(turn, tools: tools) {
                            continuation.yield(.text(text))
                        }
                    case .api(let api):
                        for try await case .text(let text) in api.reply(to: turn, tools: []) {
                            continuation.yield(.text(text))
                        }
                    }
                    onEnd(actions.count > before ? .reached : .answered)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// An agent that notes whether it was ended.
final class EndingAgent: InstalledAgent {
    private let agent: FakeInstalledAgent
    private let ended = Mutex(false)

    init(calls: [ToolCall] = [], answer: String) { agent = FakeInstalledAgent(calls: calls, answer: answer) }

    var wasEnded: Bool { ended.withLock { $0 } }
    func isReady() async -> Bool { true }
    func stop() async { ended.withLock { $0 = true } }
    func run(_ turn: Turn, tools: any Toolbox) -> AsyncThrowingStream<AgentEvent, any Error> {
        agent.run(turn, tools: tools)
    }
}

/// Counts which steps were timed.
final class Steps: Sendable {
    private let steps = Mutex<[Latency.Step]>([])
    var all: [Latency.Step] { steps.withLock { $0 } }
    @Sendable func add(_ step: Latency.Step, _: Duration) { steps.withLock { $0.append(step) } }
}

/// The whole composition with fakes at its edges.
@MainActor
final class Bench {
    let settings = FakeSettingsStore()
    let hearing = FakeUtteranceSource()
    let steps = Steps()
    let localModel = FakeLocalModel()
    let speechModels = FakeSpeechModels()
    let pilot: NotingPilot
    let composition: Composition
    private(set) var snapshot = SessionSnapshot()
    private let ends = Flag()

    final class Flag: Sendable {
        private let value = Mutex(false)
        var isSet: Bool { value.withLock { $0 } }
        func set() { value.withLock { $0 = true } }
    }

    /// Without a `decision` there is no decision model.
    init(decision: Decision? = nil, route: @escaping @Sendable (ModelChoice) throws -> ModelRoute) {
        let contact = SessionContact()
        pilot = NotingPilot(contact: contact)
        var decider = FakeDecisionModel()
        decider.problem = .notSignedIn(service: "OpenRouter")
        decider.decision = decision
        composition = Composition(
            Parts(
                settings: settings, secrets: FakeSecretStore(), hearing: hearing, enrollment: FakeVoiceEnrollment(),
                voice: FakeSpeechOutput(), voices: FakeVoiceCatalog(), decider: decider, localModel: localModel,
                speechModels: speechModels, pilot: pilot,
                emergencyStops: pilot.emergencyStops, route: route, endModels: { [ends] in ends.set() },
                services: FakeSetupServices(), permissions: FakePermissionSource()),
            contact: contact, latency: Latency(record: steps.add))
    }

    convenience init(_ agent: any InstalledAgent, decision: Decision? = nil) {
        self.init(decision: decision) { _ in .agent(agent) }
    }

    var modelsWereEnded: Bool { ends.isSet }
    var answer: String? { snapshot.entries.last { $0.role == .assistant }?.text }

    func start() async {
        await composition.start()
        Task { [weak self, session = composition.session] in
            for await snapshot in session.snapshots() {
                guard let self else { return }
                self.snapshot = snapshot
            }
        }
    }

    /// Someone says this, begun just now.
    func say(_ text: String, _ voice: VoiceMatch) {
        hearing.send(.speechStarted)
        hearing.send(.utterance(Utterance(text: text, isFinal: true, began: .now, voice: voice)))
    }

    func send(_ command: SessionCommand) async { await composition.session.send(command) }
}

/// A Keychain that refuses.
struct LockedSecretStore: SecretStore {
    struct Locked: Error {}
    func secret(_ name: SecretName) throws -> Secret? { throw Locked() }
    func save(_ secret: Secret, as name: SecretName) throws { throw Locked() }
    func remove(_ name: SecretName) throws { throw Locked() }
}
