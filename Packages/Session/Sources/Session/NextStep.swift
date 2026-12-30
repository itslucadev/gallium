import Core

/// What the user can do about a problem.
public enum NextStep: Sendable, Equatable {
    /// Enter the key of this service again.
    case enterKey(service: String)
    /// Sign in to this service, or add a key.
    case signIn(service: String)
    /// Wait, add credit, or choose another provider.
    case changeProvider(service: String)
    /// Check the network, then retry.
    case checkNetwork
    case retry
    case grant(Permission)
    /// Say what to do differently, or do this step by hand.
    case help
}

extension Problem {
    public var nextStep: NextStep {
        switch self {
        case .invalidKey(let service): .enterKey(service: service)
        case .notSignedIn(let service): .signIn(service: service)
        case .usageLimit(let service): .changeProvider(service: service)
        case .offline: .checkNetwork
        case .unavailable, .unexpected: .retry
        case .permissionMissing(let permission): .grant(permission)
        case .stuck: .help
        }
    }
}
