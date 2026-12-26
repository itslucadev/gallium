/// Whether work may already have consequences. While the user is still speaking, everything can be got ready: looking,
/// judging and thinking. What a call would do waits here, and so does every question to the user.
/// See docs/adr/0009-acting-while-the-user-speaks.md.
public struct Clearance: Sendable {
    public enum Need: Sendable {
        /// A call that no rule objects to is about to act.
        case act
        /// The user would be asked, or a rule objects and only the chosen `ConfirmationMode` lets it pass.
        case consent
    }

    private let wait: @Sendable (Need) async -> Bool

    /// - Parameter wait: Returns once it is known. False: it must not happen, now or later.
    public init(_ wait: @escaping @Sendable (Need) async -> Bool) {
        self.wait = wait
    }

    public func callAsFunction(_ need: Need) async -> Bool { await wait(need) }

    /// The user has finished speaking.
    public static let given = Clearance { _ in true }
    /// For a step that is harmless and easy to undo. It never leads to a question.
    public static let harmlessOnly = Clearance { $0 == .act }
}
