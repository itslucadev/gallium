import Core
import Foundation
import Network

extension Problem {
    /// The problem behind an HTTP status, or behind words where a service reports nothing better.
    init(service: String, status: Int?, text: String) {
        let words = text.lowercased()
        func mentions(_ parts: String...) -> Bool { parts.contains { words.contains($0) } }
        let isLimit = mentions(
            "usage limit", "rate limit", "limit reached", "limit exceeded", "hit your limit", "quota",
            "resource_exhausted", "insufficient credit", "credit balance")
        switch status {
        case 401: self = .invalidKey(service: service)
        case 403: self = isLimit ? .usageLimit(service: service) : .invalidKey(service: service)
        case 402, 429: self = .usageLimit(service: service)
        case 400, 404, 405, 413, 422: self = .unexpected(detail: "\(service): HTTP \(status ?? 0)")
        default:
            if isLimit {
                self = .usageLimit(service: service)
            } else if mentions(
                "not logged in", "/login", "authentication required", "unauthenticated", "unauthorized",
                "sign in again", "invalid_grant")
            {
                self = .notSignedIn(service: service)
            } else {
                self = .unavailable(service: service)
            }
        }
    }

    /// With a sign-in there is no key the user could correct.
    var forSignIn: Problem {
        if case .invalidKey(let service) = self { .notSignedIn(service: service) } else { self }
    }
}

enum Connectivity {
    /// Whether this Mac has a network at all. Asks nobody.
    static func isOnline() async -> Bool {
        let monitor = NWPathMonitor()
        for await path in monitor { return path.status != .unsatisfied }
        return true
    }
}
