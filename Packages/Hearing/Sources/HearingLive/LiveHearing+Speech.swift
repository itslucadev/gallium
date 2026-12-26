import Foundation
import Hearing

/// Someone is speaking. Used only by `LiveHearing`.
final class Speech {
    let id = UUID()
    /// With a little before the first word.
    var audio: [Float]
    /// What came after it and fills no block yet.
    var rest: [Float] = []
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
    /// It counts because nothing but Gallium was audible.
    var isOnlyOverGallium = false
    var began: ContinuousClock.Instant?
    var ended: ContinuousClock.Instant?
    var lastVoice = 0
    var lastPartial = 0
    var lastText = ""
    /// The loudest 16 ms, and the quietest moment right before the first word.
    var loudest: Float = 0
    var room: Float = 0
    /// Nobody has spoken for a moment.
    var isPausing = false
    /// Where in the audio that began.
    var quietFrom = 0
    /// Counts what ends a pause, so that a text never passes for more than what it was recognized from.
    var pause = 0
    /// What was said up to the pause that goes on. The final text, if nothing follows.
    var pauseText: String?
    var isPauseRecognized = false
    var isAnnounced = false
    /// The log knows that nothing about it is told before its end.
    var isWithheld = false
    var isAnnouncedLater = false
    /// Probably the sound of the Mac. Looked at once more at the end.
    var isSilenced = false

    init(audio: [Float], isHeld: Bool) {
        self.audio = audio
        self.isHeld = isHeld
    }

    func endPause() {
        pause += 1
        pauseText = nil
        isPauseRecognized = false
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
            let early = early.reduce(0) { $0 + Double($1.microphone.count) / $1.sampleRate }
            speech.keyUp =
                await (chain?.position ?? 0) + Int(early * Double(HearingRules.sampleRate)) + rules.keptAfterKey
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
            new.needsProof = situation?.playsOnSpeakers == true && !isMacKnown(block)
            new.room =
                stride(from: 0, through: recent.count - rules.pauseIsNoticedAfter, by: rules.pauseIsNoticedAfter)
                .map { Sound.level(recent[$0..<$0 + rules.pauseIsNoticedAfter]) }.min() ?? 0
            new.isOnlyOverGallium = isOnlyGalliumPlaying(block)
            speech = new
            HearingLog.began(overOwnVoice: isOwnVoiceAudible, isProven: !new.needsProof, echo: echo)
        }
        // From here on the sound of the Mac is taken out, so whoever speaks now is a person. What came before may be the
        // Mac and would swallow their first words.
        if let old = speech, old.needsProof, !old.isHeld, isMacKnown(block) {
            finish(old)
            recent = []
            segmenter = SpeechSegmenter(rules: rules)
            if segmenter.add(block.speechProbability, samples: block.audio.count) == .began {
                speech = Speech(audio: recent, isHeld: false)
                speech?.isOnlyOverGallium = isOnlyGalliumPlaying(block)
            }
        }
        recent = Array((recent + block.audio).suffix(rules.keptBeforeSpeech))
        guard let speech else { return }
        if !speech.isHeld {
            if mayBeMac(block) { speech.mayBeMac = true }
            // Another app began to play as well.
            if speech.isOnlyOverGallium, !isMacKnown(block) { speech.needsProof = true }
        }

        speech.audio += block.audio
        speech.rest = []
        if block.speechProbability >= rules.speechOn {
            // Someone went on, too quietly for `isSoft`. The block that ends the last word began before the pause.
            if speech.isPauseRecognized, speech.audio.count - speech.lastPartial >= SpeechBlock.size {
                speech.endPause()
                speech.quietFrom = speech.audio.count
            }
            speech.loudest = max(speech.loudest, Sound.peakLevel(block.audio))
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
        }
    }

    /// Looks at the audio that no block is full of yet. Recognizes often while someone speaks and at once when they
    /// pause, so that Gallium can get ready or act before the end of speech is certain.
    func follow() {
        guard let speech, speech.began != nil else { return }
        let rest = speech.rest
        let length = speech.audio.count + rest.count
        let isSoft = isSoft(speech, rest)
        // In a loud room only voice detection can tell.
        let isPausing = isSoft || speech.audio.count - speech.lastVoice >= SpeechBlock.size
        if isPausing != speech.isPausing {
            speech.isPausing = isPausing
            speech.quietFrom = isSoft ? length - rules.pauseIsNoticedAfter : speech.lastVoice
            speech.endPause()
        }
        // Blocks are long, so the end would be noticed up to a quarter of a second late.
        if isPausing, !speech.isHeld, speech.pauseText != nil, length - speech.quietFrom >= rules.pauseEndsSpeech,
            isStill(speech, rest)
        {
            finish(speech)
            segmenter = SpeechSegmenter(rules: rules)
            updateMicrophone()
            return
        }
        guard !isRecognizing, !speech.isSilenced else { return }
        let isDue =
            length - speech.lastPartial
            >= (length < rules.frequentPartials ? rules.partialEvery : rules.laterPartialEvery)
        guard isPausing ? !speech.isPauseRecognized : isDue else { return }
        speech.lastPartial = length
        speech.isPauseRecognized = isPausing
        recognize(speech, rest: rest, isPausing ? .pause : .partial)
    }

    private func isSoft(_ speech: Speech, _ rest: [Float]) -> Bool {
        let missing = max(0, rules.pauseIsNoticedAfter - rest.count)
        let end = speech.audio.suffix(missing) + rest.suffix(rules.pauseIsNoticedAfter)
        let quiet = max(speech.loudest * rules.quietShare, speech.room * rules.quietAboveRoom)
        return Sound.level(end) <= min(quiet, speech.loudest * rules.loudestQuiet)
    }

    /// Whether what voice detection has not judged yet is no louder than the pause before it. Someone may have gone on
    /// very softly.
    private func isStill(_ speech: Speech, _ rest: [Float]) -> Bool {
        let pause = speech.audio.suffix(max(0, speech.audio.count - speech.quietFrom))
        return !pause.isEmpty && Sound.level(rest) <= max(rules.gate, Sound.level(pause) * rules.quietAboveRoom)
    }

    /// Whether the Mac was audible on speakers without a recording of it that is known to work.
    private func mayBeMac(_ block: HeardBlock) -> Bool {
        let isPlaying = situation?.playsOnSpeakers == true || lastPlayed.map { block.began < $0 } == true
        return isPlaying && !isOnlyGalliumPlaying(block)
            && (!block.hasReference || echo == .noSystemAudio || !hasHeardMac)
    }

    /// Whether everything the Mac plays was taken out of this.
    private func isMacKnown(_ block: HeardBlock) -> Bool {
        isOnlyGalliumPlaying(block) || block.hasReference && echo != .noSystemAudio
    }

    /// Then its own sound is all there is, and that is known without any access. Also when it has just fallen silent.
    private func isOnlyGalliumPlaying(_ block: HeardBlock) -> Bool {
        guard let situation, toolkit?.canceller != nil, own.lastEnd != nil else { return false }
        return !situation.processes.contains(where: \.playsSound)
            && lastPlayedByOthers.map { $0 <= block.began } ?? true
    }

    func finish(_ speech: Speech) {
        self.speech = nil
        guard speech.began != nil else { return }
        speech.audio = Array(speech.audio.prefix(speech.lastVoice + rules.keptAfterSpeech))
        recognize(speech, .final)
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

    enum Moment { case partial, pause, final }

    /// One after the other; a partial text is left out while another recognition is running.
    private func recognize(_ speech: Speech, rest: [Float] = [], _ moment: Moment) {
        let isFinal = moment == .final
        guard let run, let toolkit else { return }
        let previous = recognition
        let check = VoiceCheck(prints, microphone: microphone?.microphone, rules: rules)
        let pause = speech.pause
        isRecognizing = true
        if isFinal { unfinished += 1 }
        let task = Task {
            await previous?.value
            if self.run?.id == run.id { await judge(speech, rest, moment, pause, run, toolkit, check) }
            if isFinal { finished() }
        }
        recognition = task
        Task {
            await task.value
            guard recognition == task else { return }
            isRecognizing = false
            // A pause that began meanwhile.
            follow()
        }
    }

    private func finished() {
        unfinished -= 1
        guard unfinished == 0, let speech, speech.isAnnouncedLater else { return }
        speech.isAnnouncedLater = false
        if !speech.isSilenced { announce(speech) }
    }

    private func judge(
        _ speech: Speech, _ rest: [Float], _ moment: Moment, _ pause: Int, _ run: Run, _ toolkit: HearingToolkit,
        _ check: VoiceCheck
    ) async {
        let isFinal = moment == .final
        let (audio, spoken) = (speech.audio + rest, speech.spoken)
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
            // Something may be done about what is not final yet, so there nothing the Mac may have played gets through.
            if !isFinal, isPerson, speech.mayBeMac, voice != .confirmed {
                if !speech.isWithheld { HearingLog.withheld(voice: voice, overOwnVoice: isOwnVoiceAudible) }
                speech.isWithheld = true
                return
            }
            if isFinal { publish(SpeechSummary(began: began, ended: ended, voice: voice)) }
            func log(_ loss: HearingLog.Loss) {
                HearingLog.lost(
                    loss, voice: voice, seconds: Double(spoken.count) / Double(HearingRules.sampleRate),
                    overOwnVoice: isOwnVoiceAudible)
            }
            guard isPerson else {
                if isFinal { log(speech.needsProof ? .unproven : .otherVoice) }
                if isFinal || spoken.count >= rules.enoughToGiveUp {
                    speech.isSilenced = true
                    discard(speech)
                }
                return
            }

            let text: String
            if isFinal, let known = speech.pauseText {
                text = known
            } else {
                text = try await self.text(
                    of: audio, speech, isShort: spoken.count < rules.shortSpeech, moment, toolkit)
            }
            guard self.run?.id == run.id, isFinal || self.speech === speech else { return }
            // Someone may have gone on meanwhile.
            let isPause = moment == .pause && speech.pause == pause
            if isPause { speech.pauseText = text }
            guard !text.isEmpty else {
                guard isFinal else { return }
                log(.noWords)
                return discard(speech)
            }
            guard isFinal || isPause || text != speech.lastText else { return }
            speech.lastText = text
            announce(speech)
            run.events.yield(
                .utterance(
                    Utterance(
                        id: speech.id, text: text, language: SpokenLanguage.of(text), isFinal: isFinal,
                        isPause: isPause, began: began, ended: ended, voice: voice)))
        } catch {
            fail(error, run.id)
        }
    }

    private func text(
        of audio: [Float], _ speech: Speech, isShort: Bool, _ moment: Moment, _ toolkit: HearingToolkit
    ) async throws -> String {
        let isShort = isShort && audio.count <= rules.longestAfterClip
        // What a pause brings may be the final text, so it is recognized with the same care.
        let clips = moment != .partial && isShort ? await toolkit.clips.ready() : []
        let text =
            try await clips.isEmpty
            ? toolkit.recognizer.text(of: audio, speech: speech.id)
            : ShortSpeech.text(of: audio, after: clips, with: toolkit.recognizer, patience: rules.patienceForClips)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
