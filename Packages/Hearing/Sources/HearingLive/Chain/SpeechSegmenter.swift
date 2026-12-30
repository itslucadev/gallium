/// Decides from the probability of each block where speech begins and ends.
struct SpeechSegmenter {
    enum Change: Equatable {
        case began
        case ended
    }

    private let rules: HearingRules
    private(set) var isSpeech = false
    private var pause = 0

    init(rules: HearingRules) {
        self.rules = rules
    }

    mutating func add(_ probability: Float, samples: Int) -> Change? {
        if probability >= rules.speechOn {
            pause = 0
            guard !isSpeech else { return nil }
            isSpeech = true
            return .began
        }
        guard isSpeech else { return nil }
        // Between the two thresholds it goes on, but a pause that has begun is not forgotten.
        if probability < rules.speechOff { pause += samples }
        guard pause >= rules.pauseEndsSpeech else { return nil }
        isSpeech = false
        pause = 0
        return .ended
    }
}
