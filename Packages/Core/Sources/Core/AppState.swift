/// The one state that orb, pill, menu bar and overlay show.
public enum AppState: String, Sendable, Codable, CaseIterable {
    /// Ready. The microphone may be open, but nobody is talking to Gallium.
    case idle
    /// Someone is speaking right now.
    case listening
    /// A request was accepted and Gallium works out what to do.
    case thinking
    /// Gallium acts in the user's apps.
    case working
    /// An answer is audible.
    case speaking
    /// The user took over the mouse, is in a call or dictates into another app.
    case paused
    /// The last request failed.
    case error
    /// The last request finished.
    case done
}

/// Two independent flags beside the state, never states themselves.
public struct Switches: Sendable, Codable, Equatable {
    /// Gallium hears nothing and the microphone is released.
    public var micOff: Bool
    /// Gallium answers as text only.
    public var voiceOff: Bool

    public init(micOff: Bool = false, voiceOff: Bool = false) {
        self.micOff = micOff
        self.voiceOff = voiceOff
    }
}

/// Why Gallium paused by itself.
public enum PauseReason: Sendable, Hashable, CaseIterable {
    /// The user moved the mouse during a task. Pauses the task, not the microphone.
    case takeover
    /// A call is running. Pauses the microphone, not a task; typed requests keep working.
    case call
    /// The user dictates into another app. Nothing they say counts, except with the talk key. A task goes on.
    case dictation
}
