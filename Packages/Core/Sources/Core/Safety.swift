import Foundation

/// How the safety gate ends for every action.
public enum Verdict: Sendable, Equatable {
    case allow
    case confirm(Confirmation)
    case deny(DenyReason)
}

/// What the user has to agree to before an irreversible action.
public struct Confirmation: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case send, delete, buy, pay
        /// Quit or close with possible data loss.
        case close
        /// Risky for another reason, or the risk is unknown.
        case other
    }

    public let id: UUID
    public let kind: Kind
    /// The exact target as the user sees it, for example the button label. Untrusted text.
    public let target: String
    /// Bundle identifier of the app it happens in.
    public let app: String?

    public init(id: UUID = UUID(), kind: Kind, target: String, app: String? = nil) {
        self.id = id
        self.kind = kind
        self.target = target
        self.app = app
    }
}

/// When Gallium asks before a step that is hard to undo. What is never done stays so in every mode.
public enum ConfirmationMode: String, Sendable, Codable, CaseIterable {
    /// Before every such step.
    case ask
    /// Only if the user did not clearly order the step. Always before buying and paying.
    case auto
    /// Never.
    case full
}

/// Why an action is never done.
public enum DenyReason: String, Sendable, CaseIterable {
    /// Gallium never types passwords; the user takes over at a login.
    case password
    case dangerousCommand
}

/// The way from a running task to the user.
public protocol UserContact: Sendable {
    /// Asks for consent. No answer in time counts as no.
    func confirm(_ confirmation: Confirmation) async -> Bool
    /// Asks one short question; nil if there was no answer.
    func ask(_ question: String) async -> String?
}
