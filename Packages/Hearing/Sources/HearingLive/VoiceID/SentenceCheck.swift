import Hearing

/// Collects one sentence read aloud and says whether it is good enough for a voiceprint.
struct SentenceCheck {
    enum Outcome: Equatable {
        case spoken([Float])
        case failed(EnrollmentHint)
    }

    private let rules: HearingRules
    private var segmenter: SpeechSegmenter
    private var spoken: [Float] = []
    private var room: [Float] = []
    private var waited = 0

    init(rules: HearingRules) {
        self.rules = rules
        var sentence = rules
        sentence.pauseEndsSpeech = rules.pauseEndsSentence
        segmenter = SpeechSegmenter(rules: sentence)
    }

    /// Nil until the sentence is over.
    mutating func add(_ block: HeardBlock) -> Outcome? {
        waited += block.audio.count
        if block.speechProbability >= rules.speechOn {
            spoken += block.audio
        } else if block.speechProbability < rules.speechOff {
            room.append(Sound.level(block.audio))
        }
        if segmenter.add(block.speechProbability, samples: block.audio.count) == .ended {
            return hint.map(Outcome.failed) ?? .spoken(spoken)
        }
        return !segmenter.isSpeech && waited >= rules.nothingHeardAfter ? .failed(.nothingHeard) : nil
    }

    private var hint: EnrollmentHint? {
        guard spoken.count >= rules.shortestSentence else { return .tooShort }
        let clipped = spoken.count { abs($0) >= 0.99 }
        if Float(clipped) > rules.clipped * Float(spoken.count) { return .tooLoud }
        let voice = Sound.decibels(Sound.level(spoken))
        if voice < rules.quietestSentence { return .tooQuiet }
        let quiet = room.sorted()
        if !quiet.isEmpty, voice - Sound.decibels(quiet[quiet.count / 2]) < rules.leastDistanceToNoise {
            return .tooNoisy
        }
        return nil
    }
}
