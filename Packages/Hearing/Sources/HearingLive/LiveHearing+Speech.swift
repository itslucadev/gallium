import Foundation
import Hearing

/// Someone is speaking. Used only by `LiveHearing`.
final class Speech {
    let id = UUID()
    /// With a little before the first word.
    var audio: [Float]
    /// Only the blocks in which someone speaks, for voice ID.
    var spoken: [Float] = []
    /// While the talk key is held it is meant for Gallium, whoever speaks and however long the pauses are.
    var isHeld: Bool
    /// Where the audio ends after the key went up.
    var keyUp: Int?
    /// It may come from the speakers, so only a confirmed voice counts.
    var needsProof = false
    /// The Mac became audible meanwhile, or nobody knows whether its sound is taken out. Then another voice may be a
    /// video, while a voice that is too short to tell still counts.
    var mayBeMac = false
    var began: ContinuousClock.Instant?
    var ended: ContinuousClock.Instant?
    var lastVoice = 0
    var lastPartial = 0
    var lastText = ""
    var isAnnounced = false
    var isAnnouncedLater = false
    /// Probably the sound of the Mac. Looked at once more at the end.
    var isSilenced = false

    init(audio: [Float], isHeld: Bool) {
        self.audio = audio
        self.isHeld = isHeld
    }
}

extension LiveHearing {
    // MARK: The key

    func keyChanged(_ isDown: Bool) async {
        guard isDown != isKeyDown else { return }
        isKeyDown = isDown
        // Pressed while Gallium still gets ready: it counts as soon as it can hear.
        guard run != nil else { return }
        if isDown {
            await leaveOutStranger()
            // It went up or the microphone closed meanwhile.
            guard isKeyDown else { return }
            if let speech, !speech.isHeld {
                speech.isHeld = true
                speech.needsProof = false
                speech.mayBeMac = false
                speech.isSilenced = false
            } else if speech == nil, microphone != nil {
                beginHeldSpeech()
            }
            speech?.keyUp = nil
        } else if let speech, speech.isHeld {
            speech.keyUp = await (chain?.position ?? 0) + rules.keptAfterKey
            // Nothing was recorded yet, so nothing was said.
            if chain == nil { self.speech = nil }
        }
        updateMicrophone()
    }

    /// The key vouches for what is said while it is held. What was said before joins it only in the user's voice, or if
    /// it is too short to tell: people often press the key a little late.
    private func leaveOutStranger() async {
        guard let speech, !speech.isHeld else { return }
        let check = VoiceCheck(prints, microphone: microphone?.microphone, rules: rules)
        guard check.isNeeded else { return }
        let spoken = speech.spoken
        var voice: VoiceMatch?
        if let embedder = toolkit?.embedder { voice = try? await check.match(spoken, with: embedder) }
        guard self.speech === speech else { return }
        switch voice {
        case .confirmed: return
        case .tooShort where spoken.count < rules.enoughForVoice: return
        default: break
        }
        finish(speech)
        recent = []
        segmenter = SpeechSegmenter(rules: rules)
    }

    func beginHeldSpeech() { speech = Speech(audio: recent, isHeld: true) }

    // MARK: Blocks

    func hear(_ block: HeardBlock) {
        guard !isDictated(block) else { return }
        let change = segmenter.add(block.speechProbability, samples: block.audio.count)
        if speech == nil, change == .began {
            let new = Speech(audio: recent, isHeld: false)
            new.needsProof = situation?.playsOnSpeakers == true && (!block.hasReference || echo == .noSystemAudio)
            speech = new
        }
        recent = Array((recent + block.audio).suffix(rules.keptBeforeSpeech))
        guard let speech else { return }
        if !speech.isHeld, mayBeMac(block) { speech.mayBeMac = true }

        speech.audio += block.audio
        if block.speechProbability >= rules.speechOn {
            speech.spoken += block.audio
            speech.lastVoice = speech.audio.count
            speech.began = speech.began ?? block.began
            speech.ended = block.ended
            if !speech.needsProof, !speech.isSilenced { announce(speech) }
        }

        let isOver =
            speech.isHeld
            ? speech.keyUp.map { block.end >= $0 } ?? false || speech.audio.count >= rules.longestHeldSpeech
            : change == .ended || speech.audio.count >= rules.longestSpeech
        if isOver {
            finish(speech)
            self.speech = nil
            segmenter = SpeechSegmenter(rules: rules)
            // Cut at the longest length: the next one follows without a gap.
            if change != .ended, speech.keyUp == nil { recent = [] }
            updateMicrophone()
        } else if !isRecognizing, !speech.isSilenced, speech.began != nil,
            speech.audio.count - speech.lastPartial >= rules.partialEvery
        {
            speech.lastPartial = speech.audio.count
            recognize(speech, isFinal: false)
        }
    }

    /// Whether the Mac was audible on speakers without a recording of it that is known to work.
    private func mayBeMac(_ block: HeardBlock) -> Bool {
        let isPlaying = situation?.playsOnSpeakers == true || lastPlayed.map { block.began < $0 } == true
        return isPlaying && (!block.hasReference || echo == .noSystemAudio || !hasHeardMac)
    }

    func finish(_ speech: Speech) {
        self.speech = nil
        guard speech.began != nil else { return }
        speech.audio = Array(speech.audio.prefix(speech.lastVoice + rules.keptAfterSpeech))
        recognize(speech, isFinal: true)
    }

    // MARK: Events

    /// Before any text, so that Gallium's own voice can stop at once.
    private func announce(_ speech: Speech) {
        guard !speech.isAnnounced else { return }
        // Events of the speech before it come first.
        guard unfinished == 0 || self.speech !== speech else {
            speech.isAnnouncedLater = true
            return
        }
        speech.isAnnounced = true
        run?.events.yield(.speechStarted)
    }

    func discard(_ speech: Speech) {
        guard speech.isAnnounced else { return }
        speech.isAnnounced = false
        run?.events.yield(.speechDiscarded)
    }

    // MARK: Voice ID and recognition

    /// One after the other; a partial text is left out while another recognition is running.
    private func recognize(_ speech: Speech, isFinal: Bool) {
        guard let run, let toolkit else { return }
        let previous = recognition
        let check = VoiceCheck(prints, microphone: microphone?.microphone, rules: rules)
        isRecognizing = true
        if isFinal { unfinished += 1 }
        let task = Task {
            await previous?.value
            if self.run?.id == run.id { await judge(speech, isFinal: isFinal, run, toolkit, check) }
            if isFinal { finished() }
        }
        recognition = task
        Task {
            await task.value
            if recognition == task { isRecognizing = false }
        }
    }

    private func finished() {
        unfinished -= 1
        guard unfinished == 0, let speech, speech.isAnnouncedLater else { return }
        speech.isAnnouncedLater = false
        if !speech.isSilenced { announce(speech) }
    }

    private func judge(
        _ speech: Speech, isFinal: Bool, _ run: Run, _ toolkit: HearingToolkit, _ check: VoiceCheck
    ) async {
        let (audio, spoken) = (speech.audio, speech.spoken)
        guard let began = speech.began, let ended = speech.ended else { return }
        // A partial of speech that was closed meanwhile.
        guard isFinal || self.speech === speech else { return }
        do {
            var voice = VoiceMatch.notChecked
            if !speech.isHeld, check.isNeeded {
                // Without the model nobody can vouch for the voice.
                voice = .tooShort
                if let embedder = toolkit.embedder { voice = try await check.match(spoken, with: embedder) }
            }
            guard self.run?.id == run.id else { return }
            // The key may have gone down meanwhile.
            if speech.isHeld { voice = .notChecked }
            // The voice says who it was, not whether it counts. It decides only about what the Mac may have played.
            let isPerson = speech.needsProof ? voice == .confirmed : !speech.mayBeMac || voice != .rejected
            if isFinal { publish(SpeechSummary(began: began, ended: ended, voice: voice)) }
            guard isPerson else {
                if isFinal || spoken.count >= rules.enoughToGiveUp {
                    speech.isSilenced = true
                    discard(speech)
                }
                return
            }

            let isShort = spoken.count < rules.shortSpeech && audio.count <= rules.longestAfterClip
            let clips = isFinal && isShort ? await toolkit.clips.ready() : []
            let text =
                try await
                (clips.isEmpty
                ? toolkit.recognizer.text(of: audio, speech: speech.id)
                : ShortSpeech.text(
                    of: audio, after: clips, with: toolkit.recognizer, patience: rules.patienceForClips))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard self.run?.id == run.id, isFinal || self.speech === speech else { return }
            guard !text.isEmpty else { return isFinal ? discard(speech) : () }
            guard isFinal || text != speech.lastText else { return }
            speech.lastText = text
            announce(speech)
            run.events.yield(
                .utterance(
                    Utterance(
                        id: speech.id, text: text, language: SpokenLanguage.of(text), isFinal: isFinal, began: began,
                        ended: ended, voice: voice)))
        } catch {
            fail(error, run.id)
        }
    }
}
