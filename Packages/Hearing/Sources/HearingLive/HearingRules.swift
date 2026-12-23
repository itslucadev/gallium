/// All thresholds of hearing, from ADR 0002. Lengths are in samples at 16 kHz unless they say otherwise.
struct HearingRules: Sendable {
    static let sampleRate = 16_000

    // Echo
    /// How far the reference is moved ahead of the microphone. Late by 40 ms it would be useless.
    var referenceLead = 640
    /// After the reference begins, the room still echoes what was played before it.
    var referenceSettles = 4_800
    /// Below this the Mac plays nothing.
    var referenceSilence: Float = 0.0003
    /// The canceller goes on this long after the last sound, for the room and slow speakers.
    var referenceTail = 16_000
    /// -50 dBFS: what is left of a cancelled echo is quieter in every part of a block.
    var gate: Float = 0.00316

    // Voice detection
    var speechOn: Float = 0.5
    var speechOff: Float = 0.35
    var pauseEndsSpeech = 12_000
    var keptBeforeSpeech = 8_000
    var keptAfterSpeech = 4_800
    /// Longer speech is cut into utterances: always-on, and while the key is held.
    var longestSpeech = 60 * sampleRate
    var longestHeldSpeech = 300 * sampleRate
    /// After the key goes up, for the end of the last word.
    var keptAfterKey = 2_400
    var partialEvery = 16_000

    // Voice ID
    var enoughForVoice = 32_000
    var enoughForSureVoice = 48_000
    var leastForVoice = 8_000
    var mostForVoice = 160_000
    var voiceThreshold: Float = 0.35
    var sureVoiceThreshold: Float = 0.40
    var hintThreshold: Float = 0.15

    // Enrollment
    /// How often the words read so far are looked for.
    var wordsEvery = 9_600
    var pauseEndsSentence = 19_200
    var shortestSentence = 32_000
    var nothingHeardAfter = 15 * sampleRate
    var quietestSentence: Float = -48
    var clipped: Float = 0.005
    /// Decibels between the voice and the room.
    var leastDistanceToNoise: Float = 10

    // Calls and devices
    /// The tap stays this long after the last sound, so that short sounds do not open and close it again and again.
    var referenceStaysFor = Duration.seconds(5)
    /// Dictation apps play a short sound while they record; a call keeps both open.
    var callBeginsAfter = Duration.seconds(3)
    var callEndsAfter = Duration.seconds(2)
    /// Without audio for this long the microphone is opened again.
    var microphoneIsStuckAfter = Duration.seconds(3)
    /// Gallium speaks on speakers and nothing arrives for this long: there is no access to system audio.
    var referenceIsMissingAfter = 32_000
}
