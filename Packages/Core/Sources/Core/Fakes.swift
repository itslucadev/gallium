import Synchronization

/// Toolbox for tests: records calls and answers each with the same result.
public final class FakeToolbox: Toolbox {
    private let recorded = Mutex<[ToolCall]>([])
    private let result: ToolResult

    public init(result: ToolResult = ToolResult(.done)) {
        self.result = result
    }

    public var calls: [ToolCall] { recorded.withLock { $0 } }

    public func run(_ call: ToolCall) async -> ToolResult {
        recorded.withLock { $0.append(call) }
        return result
    }
}

/// User for tests: says no and gives no answer unless told otherwise.
public struct FakeUserContact: UserContact {
    public var consents: Bool
    public var answer: UserAnswer?

    public init(consents: Bool = false, answer: UserAnswer? = nil) {
        self.consents = consents
        self.answer = answer
    }

    public func confirm(_ confirmation: Confirmation) async -> Bool { consents }
    public func ask(_ question: String) async -> UserAnswer? { answer }
}
