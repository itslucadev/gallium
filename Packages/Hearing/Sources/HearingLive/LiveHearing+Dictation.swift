import Hearing

/// Another app takes down what the user says. The microphone stays open meanwhile, for the talk key and so that the
/// next sentence is not cut off, but no word of it is kept or recognized. Used only by `LiveHearing`.
struct Dictation {
    /// When it ended. Nil while it goes on.
    var end: ContinuousClock.Instant?
    /// Someone was speaking in the last block.
    var hasVoice = false
}

extension LiveHearing {
    /// Call it whenever the pause may have changed.
    func followDictation() {
        let now = situation?.time ?? .now
        if pause == .dictation {
            guard dictation == nil || dictation?.end != nil else { return }
            dictation = Dictation()
            recent = []
            guard let speech, !speech.isHeld else { return }
            // What was said before is still for Gallium. What began with the dictation belongs to it.
            if let began = speech.began, began < now - rules.dictationIsNoticedWithin {
                finish(speech)
            } else {
                discard(speech)
                self.speech = nil
            }
            segmenter = SpeechSegmenter(rules: rules)
        } else if dictation != nil, dictation?.end == nil {
            dictation?.end = now - rules.dictationEndIsNoticedWithin
        }
    }

    /// Whether this belongs to a dictation. Held speech never does.
    func isDictated(_ block: HeardBlock) -> Bool {
        guard let dictation else { return false }
        let hasVoice = block.speechProbability >= rules.speechOff
        guard speech == nil else {
            self.dictation?.hasVoice = hasVoice
            return false
        }
        if let end = dictation.end, block.began >= end {
            // Words that go on after the end still belong to it. Noise that never stops must not make Gallium deaf.
            let goesOn = dictation.hasVoice && hasVoice && end.duration(to: block.began) < rules.dictatedWordsEndWithin
            if !goesOn {
                self.dictation = nil
                segmenter = SpeechSegmenter(rules: rules)
                return false
            }
        }
        self.dictation?.hasVoice = hasVoice
        // The soft beginning of the next sentence, but never a word of this one.
        recent = hasVoice ? [] : block.audio
        return true
    }
}
