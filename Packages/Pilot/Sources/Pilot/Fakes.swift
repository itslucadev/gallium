import Core
import Models
import Synchronization

/// Pilot for tests: replays the prepared events.
public struct FakeTaskPilot: TaskPilot {
    public var toolbox: any Toolbox
    public var events: [PilotEvent]
    public var problem: Problem?
    /// Reported if there is no problem.
    public var end: TaskEnd

    public init(
        tools: any Toolbox = FakeToolbox(), events: [PilotEvent] = [], problem: Problem? = nil,
        end: TaskEnd = .notReached(.unverified)
    ) {
        self.end = end
        toolbox = tools
        self.events = events
        self.problem = problem
    }

    public func tools(_ caution: Caution, for request: String, trust: Trust, clearance: Clearance) -> any Toolbox {
        toolbox
    }

    public func resume() {}

    public func run(
        _ turn: Turn, on route: ModelRoute, caution: Caution, trust: Trust, clearance: Clearance,
        onEnd: @escaping @Sendable (TaskEnd) -> Void
    ) -> AsyncThrowingStream<PilotEvent, any Error> {
        if problem == nil { onEnd(end) }
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: problem)
        }
    }
}

/// Screen for tests: always shows the same view.
public struct FakeScreenReader: ScreenReader {
    public var view: ScreenView

    public init(view: ScreenView = ScreenView()) {
        self.view = view
    }

    public func look() async throws -> ScreenView { view }
}

/// Safety gate for tests: always the same verdict, deny unless told otherwise.
public struct FakeSafetyGate: SafetyGate {
    public var verdict: Verdict

    public init(verdict: Verdict = .deny(.dangerousCommand)) {
        self.verdict = verdict
    }

    public func verdict(for call: ToolCall, on screen: ScreenView) async -> Verdict { verdict }
}

/// Executor for tests: records what it was told to do and touches nothing.
public final class FakeActionExecutor: ActionExecutor {
    private let recorded = Mutex<[ToolCall]>([])

    public init() {}

    public var performed: [ToolCall] { recorded.withLock { $0 } }

    public func perform(_ approved: ApprovedCall, on screen: ScreenView) async throws {
        recorded.withLock { $0.append(approved.call) }
    }
}
