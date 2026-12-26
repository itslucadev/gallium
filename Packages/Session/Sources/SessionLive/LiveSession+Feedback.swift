import Core
import Decider
import Foundation
import Hearing
import Session

/// Cards about speech that was not taken, see ADR 0007.
extension LiveSession {
    /// Whether nothing else is going on: no card, request or voice, and Gallium listens. In a call others may see the
    /// screen, also while the user chose to be heard.
    private var mayShowNotice: Bool {
        run == nil && inquiries.isEmpty && failed == nil && notice == nil && !output.isBusy && pauses.isEmpty
            && !machine.switches.micOff && !isListeningPaused
    }

    /// The card to show now. Words are not kept for later while there is none.
    func currentSpeechNotice() -> SpeechNotice? {
        guard mayShowNotice else {
            feedback.forgetWords()
            return nil
        }
        return feedback.notice
    }

    /// Follows what only hearing knows.
    func noteListening(_ listening: ListeningSnapshot) {
        isListeningPaused = listening.pause != nil || listening.isInCall
        feedback.setVoiceprint(isWeak: listening.voiceID == .enrolledElsewhere || listening.isVoiceprintOld)
        isVoiceprintElsewhere = listening.voiceID == .enrolledElsewhere
    }

    /// Speech was ignored. It is kept only if a card could ask about it.
    func wasNotTaken(_ text: String, _ language: Locale.Language?, _ speech: Speech, _ decision: Decision) {
        guard mayShowNotice else { return }
        let now = clock.now()
        if decision.isJudged {
            // A lone "yes" or "go on" would only be understood as an answer to whatever came before.
            guard !SpokenWords.isFixed(text), speech.length.map({ $0 <= rules.longestClaim }) ?? true else { return }
            feedback.wasNotMeant(
                KeptSpeech(
                    text: text, language: language, saidAt: speech.endedAt ?? now, wasVoiceUnsure: isUnsure(speech)),
                at: now)
        } else if let gap = decision.gap {
            let isUser = speech.trust == .trusted || SpokenWords.callsGallium(text)
            feedback.wasNotJudged(gap, isUser: isUser, at: now)
        }
        scheduleForgetting()
    }

    /// Speech was meant for Gallium, so it was probably the user's.
    func noteVoice(of speech: Speech) {
        if let isUnsure = isUnsure(speech) { feedback.wasMeant(isVoiceUnsure: isUnsure) }
    }

    /// "Yes, I meant you." Runs exactly those words, as a request of its own: it answers nothing and ends no pause. A
    /// click proves a hand and not a voice, so it stays untrusted.
    func claimSpeech(_ id: UUID) {
        guard mayShowNotice, let speech = feedback.claim(id, at: clock.now()) else { return }
        if let isUnsure = speech.wasVoiceUnsure { feedback.wasMeant(isVoiceUnsure: isUnsure) }
        language = speech.language ?? Phrases.language(of: speech.text, otherwise: language)
        // Like with the talk key, the user turned to Gallium on purpose. So nobody judges again whether it was meant.
        begin(Request(text: speech.text, origin: .hotkey, trust: .untrusted, language: language))
    }

    /// Why the voice did not count. Nil if it did.
    func doubt(about speech: Speech) -> VoiceDoubt? {
        switch speech.voice {
        case .confirmed, .notChecked: nil
        case .rejected: .unknown
        case .tooShort: speech.length.map { $0 > rules.shortForVoice } ?? false ? .unknown : .tooShort
        }
    }

    /// Whether the voiceprint failed to recognize this. Nil if it says nothing about the voiceprint: the speech was too
    /// short for any, or it probably was somebody else.
    private func isUnsure(_ speech: Speech) -> Bool? {
        guard speech.voice != .confirmed else { return false }
        guard doubt(about: speech) == .unknown else { return nil }
        // With the voiceprint of another microphone even the user can be far off.
        return speech.voice == .tooShort || isVoiceprintElsewhere ? true : nil
    }

    private func scheduleForgetting() {
        forgetting?.cancel()
        guard let next = feedback.nextExpiry else { return }
        forgetting = Task { [clock, weak self] in
            guard (try? await clock.sleep(next - clock.now())) != nil, !Task.isCancelled else { return }
            await self?.forgetOldSpeech()
        }
    }

    private func forgetOldSpeech() {
        feedback.forgetOld(at: clock.now())
        scheduleForgetting()
        publish()
    }
}
