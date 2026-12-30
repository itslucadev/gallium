/// A macOS permission Gallium needs.
public enum Permission: String, Sendable, Codable, CaseIterable {
    case accessibility, screenRecording, microphone, systemAudio
}

/// Everything that can go wrong and that the user can do something about. Modules throw only this, except Store.
public enum Problem: Error, Sendable, Equatable {
    /// The service rejected the key.
    case invalidKey(service: String)
    /// A key or sign-in is missing.
    case notSignedIn(service: String)
    /// The plan or credit of the service is used up.
    case usageLimit(service: String)
    /// No network.
    case offline
    /// The service failed, was too slow or dropped the connection.
    case unavailable(service: String)
    /// A permission is missing or was revoked.
    case permissionMissing(Permission)
    /// Gallium tried and does not get any further.
    case stuck
    /// Anything else. The detail is for logs only, never shown and never holding user content.
    case unexpected(detail: String)
}
