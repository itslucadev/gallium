import Decider
import Foundation
import Session

/// Decides when a card says something about speech that was not taken. Without a clock or tasks of its own.
///
/// Speech that is not meant for Gallium is the normal case in a room with people, so a card needs a reason, and every
/// card that leads to nothing makes the next one wait longer. See ADR 0007.
struct SpeechFeedback: Sendable {
    /// The open card. The session shows it only while nothing else is going on.
    private(set) var notice: SpeechNotice?

    private let rules: SessionRules
    private var memory: SpeechMemory
    /// When the card goes away by itself; nil if it stays.
    private var noticeEnds: ContinuousClock.Instant?

    // Was Gallium meant?
    /// When speech was judged as not meant for Gallium. Many in a short time are people talking to each other.
    private var ignored: [ContinuousClock.Instant] = []
    private var lastQuestion: ContinuousClock.Instant?
    /// Questions in a row that led to nothing.
    private var fruitless = 0

    // Nobody can judge.
    /// What the user knows already. Nil again once something was judged.
    private var toldGap: DecisionGap?
    private var unreachableInARow = 0
    private var lastUnreachable: ContinuousClock.Instant?

    // The voiceprint.
    /// It is old or was made with another microphone, so teaching the voice again would help.
    private var isVoiceprintWeak = false
    /// Whether the voice was unsure, for the latest speech that was meant for Gallium.
    private var voices: [Bool] = []
    private var hasOfferedTeaching = false

    init(rules: SessionRules) {
        self.rules = rules
        memory = SpeechMemory(lasts: rules.wordsLast)
    }

    var isHoldingWords: Bool { !memory.isEmpty }
    /// When `forgetOld` has something to do next.
    var nextExpiry: ContinuousClock.Instant? { [memory.nextExpiry, noticeEnds].compactMap(\.self).min() }

    // MARK: Was Gallium meant?

    /// Understood, and judged as meant for somebody else.
    mutating func wasNotMeant(_ speech: KeptSpeech, at now: ContinuousClock.Instant) {
        ignored = ignored.filter { now - $0 <= rules.conversationWindow } + [now]
        let isRepeated = memory.add(speech, at: now)
        let pause: Duration
        if SpokenWords.callsGallium(speech.text) {
            pause = rules.questionsApart.named
        } else if isRepeated, ignored.count < rules.conversationFrom {
            pause = rules.questionsApart.repeated
        } else {
            return
        }
        guard notice == nil, memory.expiry(of: speech) > now else { return }
        // 2^10 times the shortest pause is far beyond the longest silence.
        let wait = min(pause * (1 << min(fruitless, 10)), rules.longestSilence)
        guard lastQuestion.map({ now - $0 >= wait }) ?? true else { return }
        memory.offerLast()
        notice = SpeechNotice(id: speech.id, .wasGalliumMeant)
        noticeEnds = memory.expiry(of: speech)
        lastQuestion = now
        // Until something comes of it.
        fruitless += 1
    }

    /// "Yes, I meant you." The words come out once; a second call finds nothing.
    mutating func claim(_ id: UUID, at now: ContinuousClock.Instant) -> KeptSpeech? {
        guard notice?.id == id, notice?.kind == .wasGalliumMeant else { return nil }
        let speech = memory.claim(id, at: now)
        endNotice()
        if speech != nil { fruitless = 0 }
        return speech
    }

    /// Something spoken became a request. Right after a card, that is what the card was for.
    mutating func wasTaken(at now: ContinuousClock.Instant) {
        if let lastQuestion, now - lastQuestion <= rules.cardHelpsWithin { fruitless = 0 }
    }

    // MARK: Nobody can judge

    /// - Parameter isUser: It was the user or called Gallium by name. A video is no reason to ask for a key.
    mutating func wasNotJudged(_ gap: DecisionGap, isUser: Bool, at now: ContinuousClock.Instant) {
        unreachableInARow = gap == .unreachable ? unreachableInARow + 1 : 0
        guard isUser, notice == nil, toldGap != gap else { return }
        if gap == .unreachable {
            // One slow answer is no outage, and a shaky network must not bring the card again and again.
            guard unreachableInARow >= rules.unreachableFrom,
                lastUnreachable.map({ now - $0 >= rules.unreachableApart }) ?? true
            else { return }
            lastUnreachable = now
            noticeEnds = now + rules.unreachableIsShown
        }
        toldGap = gap
        notice = SpeechNotice(gap == .noKey ? .noKey : .unreachable)
    }

    mutating func wasJudged() {
        toldGap = nil
        unreachableInARow = 0
        if notice?.kind == .noKey || notice?.kind == .unreachable { endNotice() }
    }

    // MARK: The voiceprint

    mutating func setVoiceprint(isWeak: Bool) {
        guard isWeak != isVoiceprintWeak else { return }
        isVoiceprintWeak = isWeak
        voices = []
        if !isWeak, notice?.kind == .teachVoice { endNotice() }
    }

    /// Speech was meant for Gallium, and there was enough of it to know the voice.
    mutating func wasMeant(isVoiceUnsure: Bool) {
        voices = (voices + [isVoiceUnsure]).suffix(rules.voicesCounted)
        guard isVoiceprintWeak, !hasOfferedTeaching, notice == nil,
            voices.count(where: \.self) >= rules.unsureVoicesFrom
        else { return }
        hasOfferedTeaching = true
        notice = SpeechNotice(.teachVoice)
    }

    // MARK: The end

    /// Closed by the user, or its step was taken.
    mutating func close(_ id: UUID) { if notice?.id == id { endNotice() } }

    mutating func forgetOld(at now: ContinuousClock.Instant) {
        memory.forgetOld(at: now)
        if let noticeEnds, noticeEnds <= now { endNotice() }
    }

    /// Something else has begun, or Gallium does not listen any more. Cards without words may come back afterwards.
    mutating func forgetWords() {
        if notice?.kind == .wasGalliumMeant { endNotice() }
        memory.forgetEverything()
    }

    private mutating func endNotice() {
        notice = nil
        noticeEnds = nil
        memory.withdrawOffer()
    }
}
