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

/// Whether the user stands behind some words. Everything typed, said with the talk key held or said in the enrolled
/// voice is trusted, and every voice while none is enrolled. Whoever does not know says `untrusted`.
public enum Trust: String, Sendable, CaseIterable {
    case trusted
    /// Somebody else may have said it. It may ask for anything, but the user is asked before every risky step, in every
    /// `ConfirmationMode`, and it never counts as the user's order.
    case untrusted

    /// Both together: only as trusted as the less trusted one.
    public func and(_ other: Trust) -> Trust { self == .trusted ? other : .untrusted }
}

/// An answer to a question of a running task.
public struct UserAnswer: Sendable, Equatable {
    public let text: String
    public let trust: Trust

    public init(_ text: String, trust: Trust) {
        self.text = text
        self.trust = trust
    }
}

/// The way from a running task to the user.
public protocol UserContact: Sendable {
    /// Asks for consent. No answer in time counts as no.
    func confirm(_ confirmation: Confirmation) async -> Bool
    /// Asks one short question; nil if there was no answer. Whoever acts on an untrusted answer is untrusted from then on.
    func ask(_ question: String) async -> UserAnswer?
}
