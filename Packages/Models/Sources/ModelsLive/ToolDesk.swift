import Core
import Foundation

/// The only way from an agent to the tools. It is open during a turn only, waits until the agent was checked, refuses
/// malformed calls and runs one call at a time.
actor ToolDesk {
    private var toolbox: (any Toolbox)?
    private var isTrusted = false
    /// Counts turns, so that a late call never reaches the tools of the next one.
    private var turn = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var running: [UUID: Task<ToolResult, Never>] = [:]
    private var latest: Task<ToolResult, Never>?
    private var lastCallEnded = ContinuousClock.now

    /// Nil while a call is running, for example while the user is asked something.
    var idleSince: ContinuousClock.Instant? { running.isEmpty ? lastCallEnded : nil }

    /// Starts a turn. Calls wait until `trust`.
    func open(_ toolbox: any Toolbox) {
        close()
        self.toolbox = toolbox
        lastCallEnded = .now
    }

    /// The agent was checked and has no tools but Gallium's.
    func trust() {
        isTrusted = true
        resumeWaiting()
    }

    /// Ends the turn and cancels calls that are still running.
    func close() {
        turn += 1
        toolbox = nil
        isTrusted = false
        for call in running.values { call.cancel() }
        running = [:]
        latest = nil
        resumeWaiting()
    }

    func run(_ request: ToolRequest) async -> ToolResult {
        let startedIn = turn
        if toolbox != nil, !isTrusted { await withCheckedContinuation { waiting.append($0) } }
        guard let toolbox, isTrusted, turn == startedIn else {
            return ToolResult(.refused, text: "No task is running.")
        }
        let call: ToolCall
        do {
            call = try ToolCall(request)
        } catch {
            return ToolResult(.failed, text: "Not run: \(error.reason).")
        }

        let previous = latest
        let task = Task {
            _ = await previous?.value
            guard !Task.isCancelled else { return ToolResult(.refused, text: "The task was stopped.") }
            return await toolbox.run(call)
        }
        let id = UUID()
        running[id] = task
        latest = task
        let result = await task.value
        if running.removeValue(forKey: id) != nil { lastCallEnded = .now }
        return turn == startedIn ? result : ToolResult(.refused, text: "The task was stopped.")
    }

    private func resumeWaiting() {
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}
