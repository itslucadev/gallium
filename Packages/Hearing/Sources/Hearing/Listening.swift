import Foundation

public enum ListeningMode: String, Sendable, Codable, CaseIterable {
    /// The microphone is open only while the talk key is down.
    case whileKeyHeld
    /// The microphone stays open and Gallium works out who is speaking.
    case always
}

/// A microphone as the user knows it.
public struct Microphone: Sendable, Codable, Hashable, Identifiable {
    /// Stays the same when it is connected again.
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Why always-on listening pauses by itself. The microphone is released meanwhile, except during a dictation.
public enum ListeningPause: Sendable, Equatable {
    /// Stays until the call ends or the user chooses to listen anyway, also after `stop()`.
    case call
    /// The user dictates into another app. Ends with it. Nothing is recognized meanwhile, only the talk key counts.
    case dictation
    case noMicrophone
    case asleep
}

/// How Gallium keeps the sound of the Mac apart from the user.
public enum EchoHandling: Sendable, Equatable {
    /// Nothing plays, or it plays on headphones.
    case notNeeded
    case cancelling
    /// The Mac plays sound on speakers and Gallium has no access to it. Until it stops, only a confirmed voice counts.
    case noSystemAudio
}

public enum VoiceIDState: Sendable, Equatable {
    /// Nobody is enrolled: every voice counts as the user's.
    case everyVoice
    case enrolled
    /// Enrolled with another microphone only. It works, but recognizes the user less often.
    case enrolledElsewhere
}

/// What the last speech was, without what was said.
public struct SpeechSummary: Sendable, Equatable {
    public let began: ContinuousClock.Instant
    public let ended: ContinuousClock.Instant
    public let voice: VoiceMatch

    public init(began: ContinuousClock.Instant, ended: ContinuousClock.Instant, voice: VoiceMatch) {
        self.began = began
        self.ended = ended
        self.voice = voice
    }
}

/// Everything about listening that the UI can show.
public struct ListeningSnapshot: Sendable, Equatable {
    public var mode: ListeningMode
    /// The one in use, or the one that would be used.
    public var microphone: Microphone?
    public var isMicrophoneOpen: Bool
    public var pause: ListeningPause?
    /// A call is running, also while the user chose to listen anyway.
    public var isInCall: Bool
    public var echo: EchoHandling
    public var voiceID: VoiceIDState
    /// The voiceprint in use was made with older sentences. It still works, but a new one is better.
    public var isVoiceprintOld: Bool
    public var lastSpeech: SpeechSummary?

    public init(
        mode: ListeningMode = .whileKeyHeld, microphone: Microphone? = nil, isMicrophoneOpen: Bool = false,
        pause: ListeningPause? = nil, echo: EchoHandling = .notNeeded, voiceID: VoiceIDState = .everyVoice,
        lastSpeech: SpeechSummary? = nil, isInCall: Bool = false, isVoiceprintOld: Bool = false
    ) {
        self.mode = mode
        self.microphone = microphone
        self.isMicrophoneOpen = isMicrophoneOpen
        self.pause = pause
        self.echo = echo
        self.voiceID = voiceID
        self.lastSpeech = lastSpeech
        self.isInCall = isInCall
        self.isVoiceprintOld = isVoiceprintOld
    }
}

/// Decides when and how Gallium listens. What it hears comes through `UtteranceSource`.
public protocol ListeningControl: UtteranceSource {
    /// The current snapshot first, then every change. Each caller gets its own stream.
    func snapshots() -> AsyncStream<ListeningSnapshot>
    /// Loudness of what the microphone hears for the orb, 0 to 1, about 30 times a second while it is open.
    func levels() -> AsyncStream<Float>
    func setMode(_ mode: ListeningMode) async
    /// The microphone switch. While it is off, the microphone opens only for the talk key, whatever the mode, and is
    /// released before this returns. A key that is down at that moment has to be pressed again.
    func setMicrophone(isOff: Bool) async
    /// The talk key went down or up. What is said meanwhile is one utterance, however long the pauses in it are.
    func talk(_ isDown: Bool) async
    /// Gallium's own voice became audible or silent.
    func ownVoice(isAudible: Bool) async
    /// Listen although a call is running, until it ends.
    func listenDuringCall() async
}
