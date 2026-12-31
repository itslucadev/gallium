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

    /// Gallium's own voice is known this long after it was played, at the latest.
    var ownSoundArrivesWithin = Duration.milliseconds(50)
    /// The room goes on this long after it.
    var ownSoundEchoes = Duration.seconds(1)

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
    /// How often the text so far is recognized: while a sentence is short, so that Gallium can act during it, and
    /// later, when it would only cost energy.
    var partialEvery = 4_000
    var laterPartialEvery = 16_000
    var frequentPartials = 10 * sampleRate
    /// This much quiet after a word is worth a look at what was said. It ends nothing.
    var pauseIsNoticedAfter = 2_400
    /// Quiet is what is this much softer than the loudest part of the speech, or as soft as the room before it.
    var quietShare: Float = 0.06
    var quietAboveRoom: Float = 1.5
    /// Louder than this is never quiet, however loud the room is.
    var loudestQuiet: Float = 0.3

    // Short commands
    /// With less speech than this the recognizer often takes one language for another, so it also hears it after a clip.
    var shortSpeech = 24_000
    /// Together with a clip it has to fit into the 15 s that the recognizer hears at once.
    var longestAfterClip = 160_000
    /// What that may cost at a pause. It starts after `pauseIsNoticedAfter` and the first answer, and still fits into
    /// the quiet of `pauseEndsSpeech`, so the final text comes no later. Less, and a busy Mac misunderstands commands.
    var patienceForClips = Duration.milliseconds(450)

    // Voice ID
    /// Under this nobody can tell a voice.
    var leastForVoice = 8_000
    var mostForVoice = 160_000
    /// From here on it is the user, whatever the length.
    var voiceThreshold: Float = 0.35
    /// Below this it is someone else. In between nobody can tell.
    var strangerThreshold: Float = 0.25
    /// The same for speech under `enoughForVoice`, where the user often scores low.
    var shortStrangerThreshold: Float = 0.15
    var enoughForVoice = 32_000
    /// Speech that may come from the Mac is given up on after this much of it, before it is over.
    var enoughToGiveUp = 48_000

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
    /// Many apps play a short sound while they record; a call keeps both open.
    var callBeginsAfter = Duration.seconds(3)
    var callEndsAfter = Duration.seconds(2)

    // Dictation in other apps
    /// An app that has the microphone open for longer always has it open, so it is no reason to be quiet.
    var longestDictation = Duration.seconds(300)
    /// The same for apps that open it only to dictate. The longest limit known of one is 21 minutes.
    var longestKnownDictation = Duration.seconds(1_500)
    /// An app that always has the microphone open closes it this long for another device.
    var permanentReopensWithin = Duration.seconds(10)
    /// The user begins to speak up to this long before Gallium notices that an app records.
    var dictationIsNoticedWithin = Duration.milliseconds(500)
    /// So often is looked for apps that record, so the end is noticed up to this much late.
    var dictationEndIsNoticedWithin = Duration.milliseconds(250)
    /// The last words of a dictation are over after this long.
    var dictatedWordsEndWithin = Duration.seconds(3)

    /// Without audio for this long the microphone is opened again.
    var microphoneIsStuckAfter = Duration.seconds(3)
    /// Gallium speaks on speakers and nothing arrives for this long: there is no access to system audio.
    var referenceIsMissingAfter = 32_000
}
