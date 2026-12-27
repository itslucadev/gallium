import Core
import Decider
import Foundation
import Models
import Pilot
import Synchronization

/// Runs tasks on this Mac: looks, lets the model decide, judges, acts and checks.
public final class LiveTaskPilot: TaskPilot {
    /// A task that was stopped or redirected, kept for the next turn of its conversation.
    private struct Interrupted {
        var transcript: Transcript?
        var log: [String]
    }

    private let core: GatedToolbox
    private let apps: any AppControlling
    private let watch: InputWatch
    private let pointer: any PointerShowing
    private let shown = DirectToolbox.Shown()
    private let grace: Duration
    private let interrupted = Mutex<[UUID: Interrupted]>([:])

    /// - Parameters:
    ///   - contact: Shows confirmations and questions to the user.
    ///   - judge: A second opinion on risk; nil if there is no decision model.
    ///   - orderJudge: Tells whether the user ordered a step, for `ConfirmationMode.auto`; without it, that mode asks.
    ///   - mode: When to ask the user.
    public convenience init(
        contact: any UserContact, judge: RiskJudge? = nil, orderJudge: OrderJudge? = nil,
        mode: @escaping @Sendable () -> ConfirmationMode = { .ask }
    ) {
        let apps = LiveApps()
        self.init(
            access: LiveAccessibility(), capture: LiveScreenCapture(), input: LiveInput(), userInput: LiveUserInput(),
            ownMark: LiveInput.mark, apps: apps, pointer: PointerOverlay(), contact: contact, judge: judge,
            orderJudge: orderJudge, mode: mode, ownApp: Bundle.main.bundleIdentifier)
    }

    init(
        access: any AccessibilityAccess, capture: any ScreenCapturing, input: any InputPosting,
        userInput: any UserInputSource, ownMark: Int64, apps: any AppControlling, pointer: any PointerShowing,
        contact: any UserContact, judge: RiskJudge?, orderJudge: OrderJudge? = nil,
        mode: @escaping @Sendable () -> ConfirmationMode = { .ask }, ownApp: String?,
        limits: GatedToolbox.Limits = GatedToolbox.Limits(),
        pace: LiveActionExecutor.Pace = LiveActionExecutor.Pace(), grace: Duration = .seconds(1)
    ) {
        let reader = LiveScreenReader(access: access, capture: capture, apps: apps, ownApp: ownApp)
        let executor = LiveActionExecutor(reader: reader, input: input, apps: apps, pointer: pointer, pace: pace)
        core = GatedToolbox(
            reader: reader, executor: executor, apps: apps, contact: contact, judge: judge, orderJudge: orderJudge,
            mode: mode, ownApp: ownApp, limits: limits)
        self.apps = apps
        watch = InputWatch(source: userInput, ownMark: ownMark)
        self.pointer = pointer
        self.grace = grace
    }

    public func tools(_ caution: Caution, for request: String, trust: Trust, clearance: Clearance) -> any Toolbox {
        DirectToolbox(
            core: core, watch: watch, caution: caution, order: request, trust: trust, clearance: clearance,
            shown: shown, pointer: pointer)
    }

    public func prepare(conversation: UUID, instructions: String, on route: ModelRoute, model: String?) async {
        guard case .agent(let agent) = route else { return }
        await agent.prepare(
            conversation: conversation,
            instructions: PilotPrompt.instructions(instructions, defaults: await apps.defaults()), model: model)
    }

    public func resume() { watch.resume() }

    /// An element for every time the user pressed Esc twice. Tasks stop by themselves; this is for everything else
    /// that has to stop, such as the voice.
    public func emergencyStops() -> AsyncStream<Void> { watch.emergencyStops() }

    public func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, trust: Trust, clearance: Clearance,
        onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        AsyncThrowingStream { continuation in
            // The newest words count even if they share a message with those of somebody else.
            let order = trust == .trusted ? Self.words(in: turn.messages).last ?? "" : ""
            let own = Self.words(in: turn.messages.filter { $0.trust == .trusted }) + [order]
            let run = Run(
                caution: caution, trust: trust, clearance: clearance, request: own.joined(separator: "\n"),
                order: order, grace: grace
            ) { [pointer] isPaused in
                continuation.yield(isPaused ? .paused : .resumed)
                Task { await pointer.think(!isPaused) }
            }
            let tools = RunToolbox(
                core: core, run: run, isWatched: watch.add(run),
                mayHaveClicked: { [watch] in watch.mayHaveClicked(since: $0) }
            ) { continuation.yield($0) }
            Task { await tools.work() }
            let speech = Speech()
            let task = Task {
                let instructions = PilotPrompt.instructions(turn.instructions, defaults: await apps.defaults())
                let work = TaskLoop(
                    turn: turn, instructions: instructions, run: run, tools: tools, speech: speech
                ) { continuation.yield($0) }
                let earlier = interrupted.withLock { $0.removeValue(forKey: turn.conversation) }
                switch route {
                case .api(let model):
                    try await work.run(model, earlier: earlier?.transcript) { transcript in
                        self.remember(Interrupted(transcript: transcript, log: tools.log), for: turn.conversation)
                    }
                case .agent(let agent):
                    try await work.run(agent, earlier: earlier?.log ?? []) {
                        self.remember(Interrupted(log: tools.log), for: turn.conversation)
                    }
                }
            }
            // The brake must not wait for a model that does not react to being cancelled.
            let id = run.onStop {
                task.cancel()
                continuation.finish(throwing: CancellationError())
            }
            Task {
                let result = await task.result
                run.removeStopHandler(id)
                let wasStopped = run.isStopped
                // Whatever still holds the tools can do nothing with them from here on.
                run.stop()
                tools.close()
                watch.remove(run)
                await pointer.hide()
                switch result {
                case .success:
                    if !wasStopped { onEnd(tools.end(claim: speech.claim)) }
                    continuation.finish()
                case .failure(let error): continuation.finish(throwing: wasStopped ? CancellationError() : error)
                }
            }
            continuation.onTermination = { if case .cancelled = $0 { run.stop() } }
        }
    }

    /// What was said, without the notes and screens that Gallium adds.
    private static func words(in messages: [Message]) -> [String] {
        messages.filter { $0.role == .user }.flatMap(\.parts).compactMap {
            if case .text(let text) = $0, !text.hasPrefix("[Gallium]"), !text.hasPrefix("[Note from Gallium]") {
                text
            } else {
                nil
            }
        }
    }

    private func remember(_ task: Interrupted, for conversation: UUID) {
        guard !task.log.isEmpty else { return }
        interrupted.withLock { interrupted in
            // Old ones hold screenshots and are of no use any more.
            if interrupted.count > 3 { interrupted.removeAll() }
            interrupted[conversation] = task
        }
    }
}

extension LiveTaskPilot {
    /// Connects the decision model for `ConfirmationMode.auto`. Without a key the user is asked.
    public static func orderJudge(_ model: any DecisionModel) -> OrderJudge {
        { call, screen, kind, request in
            try await model.isOrdered(call, kind, by: request, on: screen).answer
        }
    }

    /// The decision model cannot tell what the step would do.
    private struct NoAnswer: Error {}

    /// Connects the decision model as the second opinion on risk. Without a key there is no second opinion and the
    /// rules decide alone. So they do after any other failure, unless there is a reason to be careful.
    public static func judge(_ model: any DecisionModel) -> RiskJudge {
        { call, screen in
            do {
                let risk = try await model.risk(of: call, on: screen)
                guard risk.confidence > 0 else { throw NoAnswer() }
                return risk.answer
            } catch Problem.notSignedIn {
                return nil
            }
        }
    }
}
