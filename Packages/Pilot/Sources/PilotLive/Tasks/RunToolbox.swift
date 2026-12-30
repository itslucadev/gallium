import Core
import Pilot
import Synchronization

/// The tools of one task. Useless as soon as the task has ended, even for an agent that still runs.
final class RunToolbox: Toolbox {
    private struct State {
        var monitor = ProgressMonitor()
        var shown: ScreenState?
        var problem: Problem?
        var callsAfterStuck = 0
        /// When the model got the last result, or the first screen.
        var lastResult = ContinuousClock.now
    }

    private struct Job {
        let call: ToolCall
        let reply: CheckedContinuation<ToolResult, Never>
    }

    private let core: GatedToolbox
    private let run: Run
    /// Whether the user can stop this run. If not, nothing may act.
    private let isWatched: Bool
    private let mayHaveClicked: @Sendable (ContinuousClock.Instant) -> Bool
    private let emit: @Sendable (PilotEvent) -> Void
    private let state = Mutex(State())
    private let jobs: AsyncStream<Job>
    private let queue: AsyncStream<Job>.Continuation

    init(
        core: GatedToolbox, run: Run, isWatched: Bool,
        mayHaveClicked: @escaping @Sendable (ContinuousClock.Instant) -> Bool,
        emit: @escaping @Sendable (PilotEvent) -> Void
    ) {
        self.mayHaveClicked = mayHaveClicked
        self.core = core
        self.run = run
        self.isWatched = isWatched
        self.emit = emit
        (jobs, queue) = AsyncStream.makeStream()
    }

    /// Works on the calls in order until `close`. An agent calls from a server that knows nothing about the task, so
    /// this keeps everything, questions to the user included, inside the task that started it.
    func work() async {
        for await job in jobs { job.reply.resume(returning: await perform(job.call)) }
    }

    func close() { queue.finish() }

    var isStuck: Bool { state.withLock { $0.monitor.isStuck } }
    var needsCheck: Bool { state.withLock { $0.monitor.needsCheck } }
    var problem: Problem? { state.withLock { $0.problem } }
    var log: [String] { state.withLock { $0.monitor.log } }
    /// The agent was told to stop and goes on anyway.
    var ignoresStuck: Bool { state.withLock { $0.callsAfterStuck >= 5 } }
    var actions: Int { state.withLock { $0.monitor.actions } }
    func end(claim: (goal: GoalClaim, actions: Int)?) -> TaskEnd { state.withLock { $0.monitor.end(claim: claim) } }
    /// Tells everybody that the last step was looked at.
    func reportCheck(_ view: ScreenView) {
        markChecked()
        if !run.isStopped { emit(.acted(.look, ToolResult(.done, screen: view))) }
    }
    private func markChecked() { state.withLock { $0.monitor.markChecked() } }

    /// Looks without the model asking for it, and always returns the whole screen.
    /// Nil without the permission: a question can be answered without a screen, and an action will name the problem.
    /// - Parameter isFresh: Whether a look from right before the request will not do.
    func firstLook(isFresh: Bool = false) async throws -> ScreenView? {
        let outcome =
            isFresh
            ? await core.perform(.look, in: run, shown: nil)
            : await core.firstLook(in: run, mayHaveClicked: mayHaveClicked)
        if case .permissionMissing = outcome.problem { return nil }
        if let problem = outcome.problem { throw problem }
        state.withLock { state in
            state.shown = outcome.screen
            state.lastResult = .now
        }
        return outcome.screen?.view
    }

    func run(_ call: ToolCall) async -> ToolResult {
        await withCheckedContinuation { reply in
            if case .terminated = queue.yield(Job(call: call, reply: reply)) {
                reply.resume(returning: ToolResult(.refused, text: "The task was stopped."))
            }
        }
    }

    private func perform(_ call: ToolCall) async -> ToolResult {
        guard !run.isStopped else { return ToolResult(.refused, text: "The task was stopped.") }
        let (shown, isStuck) = state.withLock { state in
            if state.monitor.isStuck { state.callsAfterStuck += 1 }
            return (state.shown, state.monitor.isStuck)
        }
        guard !isStuck else { return ToolResult(.refused, text: PilotPrompt.stuck) }

        let start = ContinuousClock.now
        PilotTiming.model.took(since: state.withLock { $0.lastResult })
        defer {
            state.withLock { $0.lastResult = .now }
            PilotTiming.call.took(since: start)
        }
        let outcome =
            isWatched
            ? await core.perform(call, in: run, shown: shown)
            : Outcome(effect: .failed, text: "Not possible.", problem: .permissionMissing(.accessibility))
        var text = outcome.text
        var screen = outcome.screen
        let nowStuck = state.withLock { state in
            state.monitor.record(call, outcome.effect, before: shown)
            if let problem = outcome.problem { state.problem = problem }
            if let new = screen {
                if let shown, new.looksLike(shown) {
                    // The model still has this picture; sending it again only costs time and money.
                    screen = nil
                    text += (text.isEmpty ? "" : " ") + "The screen looks exactly as before."
                } else {
                    state.shown = new
                }
            }
            return state.monitor.isStuck
        }
        if screen?.hasMoreElements == true { text += " Not all elements are listed." }
        if nowStuck { text += " " + PilotPrompt.stuck }
        let result = ToolResult(
            outcome.effect == .refused ? .refused : outcome.effect == .failed ? .failed : .done, text: text,
            screen: screen?.view)
        if !run.isStopped {
            // The model may know this screen already, others do not.
            emit(
                .acted(
                    call,
                    call == .look ? ToolResult(result.outcome, text: text, screen: outcome.screen?.view) : result))
        }
        return result
    }
}

/// The tools for single direct actions without a task around them.
final class DirectToolbox: Toolbox {
    /// Shared by all direct calls: a click refers to the look before it.
    final class Shown: Sendable {
        let state = Mutex<ScreenState?>(nil)
    }

    private let core: GatedToolbox
    private let watch: InputWatch
    private let caution: Caution
    private let order: String
    private let trust: Trust
    private let clearance: Clearance
    private let shown: Shown
    private let pointer: any PointerShowing

    init(
        core: GatedToolbox, watch: InputWatch, caution: Caution, order: String, trust: Trust,
        clearance: Clearance, shown: Shown, pointer: any PointerShowing
    ) {
        self.trust = trust
        self.clearance = clearance
        self.order = order
        self.pointer = pointer
        self.core = core
        self.watch = watch
        self.caution = caution
        self.shown = shown
    }

    func run(_ call: ToolCall) async -> ToolResult {
        // A single action is over before a pause would make sense, so only the emergency brake counts.
        let run = Run(
            caution: caution, trust: trust, clearance: clearance, order: order, isSingleCall: true,
            grace: .seconds(3600))
        guard watch.add(run) else { return ToolResult(.failed, text: "Accessibility permission is missing.") }
        defer { watch.remove(run) }
        let before = shown.state.withLock { $0 }
        let outcome = await withTaskCancellationHandler {
            await core.perform(call, in: run, shown: before)
        } onCancel: {
            run.stop()
        }
        await pointer.hide()
        if let screen = outcome.screen { shown.state.withLock { $0 = screen } }
        return ToolResult(
            outcome.effect == .refused ? .refused : outcome.effect == .failed ? .failed : .done, text: outcome.text,
            screen: outcome.screen?.view)
    }
}
