import Core
import Decider
import Foundation
import Hearing
import Session

/// Someone is speaking.
struct Speech: Sendable {
    let id = UUID()
    /// The first text of it fixes the utterance.
    var utterance: UUID?
    /// The confirmation or question this can answer: it was on the screen before the first word.
    var inquiry: UUID?
    /// Gallium itself was speaking or had just stopped.
    let mayBeEcho: Bool
    /// When Gallium's own voice ended before that.
    let quietSince: ContinuousClock.Instant?
    let interruptedVoice: Bool
    /// The task was already paused by the user's mouse.
    let beganInPause: Bool
    var isHotkey: Bool
    /// These words were an order to stop or be quiet, and it was followed before the end of speech.
    var followed: (text: String, isStop: Bool)?
    /// How many words sounded like an order to stop before recognition may have changed its mind.
    var stopWords = 0
    var voice = VoiceMatch.notChecked
    /// From the first to the last word. Nil if hearing did not measure it.
    var length: Duration?
    /// When the last word ended.
    var endedAt: ContinuousClock.Instant?

    /// The voice is not checked while the talk key is held or nobody is enrolled. Everybody else has to be recognized.
    var trust: Trust { voice == .confirmed || voice == .notChecked ? .trusted : .untrusted }
}

struct HearingState {
    /// Events of any other stream are dropped.
    var stream: UUID?
    /// Whether hearing was started. With the microphone switched off it opens the microphone only for the talk key.
    var isOpen = false
    /// Hearing failed. If it was ended from outside instead, Gallium is quitting.
    var mayTryAgain = false
    /// The last opening or closing; the next one waits for it.
    var work: Task<Void, Never>?
    var speech: Speech?
    var talkKeyIsDown = false
    /// The key silenced the voice; the speech that follows counts as the interruption.
    var keyInterruptedVoice = false
    /// Speech is judged one after the other.
    var judging: Task<Void, Never>?
    /// How many sentences are still being judged. Until then nothing newer goes ahead, or the older one would replace it.
    var unjudged = 0
    /// What was done about words before the speech was over.
    var ahead: Ahead?
    /// Changes when speech that is still being judged must not start anything any more.
    var epoch = 0
    /// The last word to hearing about Gallium's own voice.
    var told: Task<Void, Never>?
}

extension LiveSession {
    // MARK: The microphone

    /// Starts hearing and applies the microphone switch. Returns when it is done, with a microphone that was switched
    /// off released.
    func updateHearing() async {
        let previous = ears.work
        let work = Task {
            await previous?.value
            await openOrClose()
        }
        ears.work = work
        await work.value
    }

    private func openOrClose() async {
        if ears.isOpen, ears.stream == nil {
            await parts.hearing.stop()
            ears.isOpen = false
            hearingStatus = .off
        }
        let isOff = machine.switches.micOff
        await parts.hearing.setMicrophone(isOff: isOff)
        defer { publish() }
        // Switched again meanwhile: the next round already waits.
        guard isStarted, !ears.isOpen, machine.switches.micOff == isOff else { return }
        let id = UUID()
        ears.stream = id
        ears.isOpen = true
        ears.mayTryAgain = false
        hearingStatus = .starting
        let events = parts.hearing.start()
        Task { [weak self] in
            do {
                for try await event in events { await self?.handle(event, from: id) }
                await self?.hearingEnded(id, nil)
            } catch {
                await self?.hearingEnded(id, error)
            }
        }
    }

    /// From now on nothing is heard, even before the microphone is closed.
    func goDeaf() {
        ears.stream = nil
        ears.talkKeyIsDown = false
        forgetSpeech()
    }

    func forgetSpeech() {
        ears.speech = nil
        abandonAhead()
        heard = nil
        releaseVoice()
        showWhatSpeechHid()
    }

    func follow(_ listening: ListeningSnapshot) {
        isMicrophoneOpen = listening.isMicrophoneOpen
        noteListening(listening)
        setCall(listening.pause == .call)
        setDictation(listening.pause == .dictation)
        if listening.pause == .noMicrophone, hearingStatus == .ready { hearingStatus = .noMicrophone }
        if listening.pause != .noMicrophone, hearingStatus == .noMicrophone { hearingStatus = .ready }
        publish()
    }

    private func hearingEnded(_ id: UUID, _ error: (any Error)?) async {
        guard ears.stream == id else { return }
        machine.handle(.speechIgnored)
        goDeaf()
        await parts.hearing.stop()
        // Started again meanwhile.
        guard ears.stream == nil else { return }
        ears.isOpen = false
        ears.mayTryAgain = error != nil
        hearingStatus = .failed(error as? Problem ?? .unavailable(service: "microphone"))
        publish()
    }

    private func handle(_ event: HearingEvent, from stream: UUID) {
        guard ears.stream == stream else { return }
        switch event {
        case .preparing(let progress): hearingStatus = .preparing(progress: progress)
        case .ready: hearingStatus = .ready
        case .speechStarted: speechStarted()
        case .utterance(let utterance): heard(utterance)
        case .speechDiscarded:
            // The last look at the words found none, but there was a "stop" before.
            if let speech = ears.speech, speech.stopWords > 0, speech.followed == nil {
                _ = followFixedOrder("", speech)
            }
            ignoreSpeech(ears.speech?.id)
        }
        publish()
    }

    func talk(_ isDown: Bool) {
        ears.talkKeyIsDown = isDown && isStarted
        guard ears.talkKeyIsDown else { return }
        ears.speech?.isHotkey = true
        ears.keyInterruptedVoice = output.isBusy
        interruptVoice()
        prepareToDecide()
    }

    // MARK: Speech

    private func speechStarted(canAnswer: Bool = true) {
        // With the microphone switched off only the key opens it, even if a short word is noticed after it went up.
        let isHeld = ears.talkKeyIsDown || machine.switches.micOff
        let inquiry = inquiries.first.flatMap { canAnswer && !mayBeEcho && isAnswerable($0) ? $0.id : nil }
        ears.speech = Speech(
            inquiry: inquiry, mayBeEcho: mayBeEcho, quietSince: output.endedAt,
            interruptedVoice: output.isBusy || (ears.talkKeyIsDown && ears.keyInterruptedVoice),
            beganInPause: canAnswer && pauses.contains(.takeover), isHotkey: isHeld)
        ears.keyInterruptedVoice = false
        if isHeld { interruptVoice() }
        holdVoice()
        heard = nil
        machine.handle(isHeld ? .heldSpeechStarted : .speechStarted)
        prepareToDecide()
    }

    private func prepareToDecide() {
        Task { [parts] in await parts.decider.prepare() }
        // Never during a request: a look renumbers the controls the task works with.
        if run == nil {
            startLook()
            getReady()
        }
    }

    private func heard(_ utterance: Utterance) {
        if ears.speech == nil || ears.speech?.utterance.map({ $0 != utterance.id }) == true {
            // Nobody said when this began, so it can not answer anything.
            speechStarted(canAnswer: false)
        }
        ears.speech?.utterance = utterance.id
        heard = utterance.text
        guard var speech = ears.speech else { return }
        speech.voice = utterance.voice
        let isEcho =
            mayBeEcho(speech, began: utterance.began) && self.isEcho(utterance.text, utterance.voice)
        // The user speaks, not somebody else or the Mac: the answer is over, whoever they talk to.
        let isMeant = !inquiries.isEmpty || SpokenWords.areMoreThanListening(utterance.text)
        if !isEcho, speech.trust == .trusted, isMeant, !utterance.text.isBlank { interruptVoice() }
        if isEcho {
            SessionLog.echo(isFinal: utterance.isFinal, voice: utterance.voice)
        } else {
            // With more words it was the beginning of something else: "Wait for the download".
            let count = SpokenWords.count(utterance.text)
            if SpokenWords.isStop(utterance.text) {
                speech.stopWords = count
            } else if count > speech.stopWords {
                speech.stopWords = 0
            }
            ears.speech?.stopWords = speech.stopWords
        }
        guard utterance.isFinal else {
            if utterance.isPause, !isEcho, followFixedOrder(utterance.text, speech) {
                ears.speech?.followed = (utterance.text, !SpokenWords.isQuiet(utterance.text))
                return
            }
            return goAhead(with: utterance, speech)
        }
        ears.speech = nil
        speech.endedAt = utterance.ended ?? clock.now()
        if let began = utterance.began, let ended = utterance.ended { speech.length = ended - began }
        let text = utterance.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ears.ahead?.utterance != utterance.id { abandonAhead() }
        // Nothing was added, or only the same once more: "Wait. Stop!"
        if let followed = speech.followed,
            SpokenWords.isSame(followed.text, text) || SpokenWords.isQuiet(text)
                || followed.isStop && soundsLikeStop(text, speech)
        {
            return ignoreSpeech(speech.id)
        }
        if ears.ahead?.isStopped == true { return ignoreSpeech(speech.id) }
        if confirmTrial(text, speech) { return }
        let mayBeEcho = mayBeEcho(speech, began: utterance.began)
        if mayBeEcho || !(inquiries.first.map { isAnswerable($0, at: utterance.began) } ?? false) {
            speech.inquiry = nil
        }
        guard !text.isEmpty, !isEcho else { return ignoreSpeech(speech.id) }

        if let inquiry = inquiries.first, let confirmation = inquiry.confirmation {
            switch SpokenWords.consent(text, to: confirmation.kind) {
            case .yes:
                if speech.inquiry == inquiry.id, speech.trust == .trusted {
                    interruptVoice()
                    answer(inquiry.id, .yes)
                } else {
                    inquiries[0].wasYesIgnored = true
                    inquiries[0].voiceDoubt = doubt(about: speech)
                    noteVoice(of: speech)
                }
                return ignoreSpeech(speech.id)
            case .no:
                interruptVoice()
                if SpokenWords.isStop(text) { return stop() }
                answer(inquiry.id, .no)
                return ignoreSpeech(speech.id)
            case .unclear:
                // Counts as no, and may still be a correction. Someone else may be talking about anything, so there it
                // is a no only if Gallium was meant.
                if speech.inquiry == inquiry.id, speech.voice != .rejected { answer(inquiry.id, .no) }
            }
        }
        if followFixedOrder(text, speech) { return ignoreSpeech(speech.id) }
        if endsPause(text) {
            // The task goes on without another check. So the user must hold the talk key or be known by voice, and must
            // have seen the pause; a video or Gallium's own voice does not count.
            if speech.isHotkey || speech.voice == .confirmed, speech.beganInPause, knewOfPause(at: utterance.began),
                !mayBeEcho
            {
                parts.pilot.resume()
            }
            return ignoreSpeech(speech.id)
        }
        // Any other request would end the pause as well.
        guard !needsTrust(speech) else { return ignoreSpeech(speech.id) }

        let previous = ears.judging
        let epoch = ears.epoch
        let ahead = ears.ahead ?? Ahead(utterance.id)
        ears.ahead = nil
        ears.unjudged += 1
        ears.judging = Task {
            await previous?.value
            await judge(text, utterance.language, speech, ahead, epoch)
            if ears.epoch == epoch { ears.unjudged -= 1 }
        }
    }

    /// "Stop" and "be quiet" need no model and no end of speech, and may come from anyone. Only while there is something
    /// to end.
    private func followFixedOrder(_ text: String, _ speech: Speech) -> Bool {
        guard run != nil || output.isBusy || speech.interruptedVoice else { return false }
        if soundsLikeStop(text, speech) {
            interruptVoice()
            stop()
            // The sentence may still go on, with another request.
            ears.ahead = nil
            return true
        }
        guard SpokenWords.isQuiet(text) else { return false }
        output.quietRun = run?.id
        interruptVoice()
        return true
    }

    /// Recognition often turns a short word into another one when a speaker was loud, so the first one counts too.
    private func soundsLikeStop(_ text: String, _ speech: Speech) -> Bool {
        SpokenWords.isStop(text) || speech.stopWords > 0 && SpokenWords.count(text) <= speech.stopWords
    }

    func mayBeEcho(_ speech: Speech, began: ContinuousClock.Instant?) -> Bool {
        // Hearing notices speech a little after it began, so its own measurement is the stricter one.
        speech.mayBeEcho || isBefore(began, speech.quietSince.map { $0 + rules.echoTail })
    }

    /// Whether the user has the mouse and this could be somebody else, who must not get the task going again.
    private func needsTrust(_ speech: Speech) -> Bool { pauses.contains(.takeover) && speech.trust == .untrusted }

    /// Gallium's own voice is never the enrolled one, so there a few misheard words do not make it a person.
    private func isEcho(_ text: String, _ voice: VoiceMatch) -> Bool {
        // Ending something by mistake is harmless, not being able to end it is not.
        if SpokenWords.isStop(text) || SpokenWords.isQuiet(text) { return false }
        return SpokenWords.isEcho(text, of: output.script)
            || (voice == .rejected && SpokenWords.isNearlyEcho(text, of: output.script))
    }

    private func isBefore(_ moment: ContinuousClock.Instant?, _ other: ContinuousClock.Instant?) -> Bool {
        guard let moment, let other else { return false }
        return moment < other
    }

    /// Nobody meant Gallium. Shown only if nobody has begun to speak again.
    private func ignoreSpeech(_ id: UUID?) {
        guard ears.speech == nil || ears.speech?.id == id else { return }
        ears.speech = nil
        abandonAhead()
        heard = nil
        releaseVoice()
        machine.handle(.speechIgnored)
        showWhatSpeechHid()
    }

    /// Speech ends what is shown. If nothing came of it, that still counts.
    private func showWhatSpeechHid() {
        if let run {
            if !pauses.contains(.takeover), [.idle, .paused].contains(machine.state) {
                machine.handle(.requestAccepted)
                if run.kind == .task { machine.handle(.taskStarted) }
            }
        } else if let failed, machine.problem == nil {
            machine.handle(.failed(failed.problem))
        }
    }

    private func judge(
        _ text: String, _ spokenIn: Locale.Language?, _ speech: Speech, _ ahead: Ahead, _ epoch: Int
    ) async {
        // A first step that has begun is worth waiting for: it must not happen twice.
        await ahead.work?.value
        guard ears.epoch == epoch else { return }
        let isReply =
            speech.inquiry != nil && speech.inquiry == inquiries.first?.id && inquiries.first?.question != nil
        let origin: RequestOrigin = speech.isHotkey ? .hotkey : isReply ? .reply : .speech
        let decided: Decided
        if isReply {
            // The look began with the first word, unless a task was running then.
            let screen = run == nil ? await (isLookFresh ? lastLook?.value : look()) : nil
            decided = await decide(text, origin: origin, screen: screen)
            take(decided.decision)
        } else if let last = ahead.steps.last, ahead.isAllDone(text) {
            // Every part of it was judged before it was done.
            decided = Decided(decision: Decision(.act(last.call), source: .model), screen: last.result.screen)
        } else {
            decided = await decide(text, speech, ahead)
        }
        guard ears.epoch == epoch else { return }
        var steps = ahead.steps
        if [.ignore, .chat].contains(decided.decision.route) {
            undoFirstSteps(steps)
            steps = []
        }

        // Without a judgement nobody knows whether Gallium was meant. Only the user gets the benefit of the doubt.
        let isDoubtful = speech.trust == .untrusted && !decided.decision.isJudged
        if !origin.isExplicit, isDoubtful || decided.decision.route == .ignore {
            if isDoubtful, isReply, inquiries.first?.id == speech.inquiry {
                inquiries[0].wasAnswerIgnored = true
                inquiries[0].voiceDoubt = doubt(about: speech)
            }
            wasNotTaken(text, spokenIn, speech, decided.decision)
            ignoreSpeech(speech.id)
        } else if needsTrust(speech) {
            // The pause may have begun meanwhile.
            ignoreSpeech(speech.id)
        } else if isReply, let inquiry = inquiries.first, inquiry.id == speech.inquiry {
            noteVoice(of: speech)
            interruptVoice()
            answer(inquiry.id, .text(text, speech.trust))
            ignoreSpeech(speech.id)
        } else {
            noteVoice(of: speech)
            interruptVoice()
            releaseVoice()
            language = spokenIn ?? Phrases.language(of: text, otherwise: language)
            begin(Request(text: text, origin: origin, trust: speech.trust, language: language), decided, steps: steps)
        }
        publish()
    }

    /// Speech that was not judged yet starts nothing any more.
    func forgetPendingSpeech() {
        ears.epoch += 1
        ears.judging?.cancel()
        ears.judging = nil
        ears.unjudged = 0
    }
}

extension Decision {
    /// Whether the decision model answered. Fixed phrases alone do not tell who was meant.
    var isJudged: Bool { source == .model || judgements != nil }
}
