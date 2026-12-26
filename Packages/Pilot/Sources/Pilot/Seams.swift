import Core

/// Reads the screen: screenshot and accessibility tree, without Gallium's own windows.
public protocol ScreenReader: Sendable {
    /// Throws a `Problem` if a permission is missing.
    func look() async throws -> ScreenView
}

/// Judges every action in code. No prompt, model reply or setting can change the verdict. Whether the user is asked
/// before a step that needs a yes depends on the `ConfirmationMode`.
public protocol SafetyGate: Sendable {
    func verdict(for call: ToolCall, on screen: ScreenView) async -> Verdict
}

/// An action that passed the safety gate. Only the Pilot package can create one.
public struct ApprovedCall: Sendable, Equatable {
    public let call: ToolCall

    package init(_ call: ToolCall) {
        self.call = call
    }
}

/// Clicks, types, scrolls and opens. Takes approved calls only, so nothing gets around the gate.
public protocol ActionExecutor: Sendable {
    /// Throws a `Problem` if the action could not be done.
    func perform(_ approved: ApprovedCall, on screen: ScreenView) async throws
}
