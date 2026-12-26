import Decider
import Foundation
import Session
import Testing

@testable import SessionLive

/// The rules for cards about speech that was not taken, without a session.
struct SpeechFeedbackTests {
    private let start = ContinuousClock.now
    private let rules = SessionRules()

    /// Says something that was judged as not meant for Gallium, seconds after the start, and returns the open card.
    @discardableResult
    private func say(_ text: String, at seconds: Double, _ feedback: inout SpeechFeedback) -> SpeechNotice? {
        let now = start + .seconds(seconds)
        feedback.forgetOld(at: now)
        feedback.wasNotMeant(KeptSpeech(text: text, language: nil, saidAt: now), at: now)
        return feedback.notice
    }

    // MARK: Evidence

    @Test(arguments: [
        ("Gallium, open the mail", true), ("Hey Gallium wie spät ist es", true), ("open the mail, Gallium!", true),
        ("Galium open the mail", true), ("Kallium, öffne die Mail", true), ("Galliumm", true),
        ("we tested Gallium yesterday at work", false), ("the valium is empty", false), ("gallery open", false),
        ("open the mail", false), ("hey you", false), ("hey", false), ("", false),
    ])
    func theNameCountsOnlyAsACall(text: String, isCall: Bool) {
        #expect(SpokenWords.callsGallium(text) == isCall)
    }

    @Test(arguments: [
        ("turn the lights off", "Turn the lights off!", true),
        ("mach bitte das Licht aus", "mach das Licht aus", true),
        ("turn the lights off", "turn the music off now", false),
        ("right", "right", false), ("ja ja", "ja ja", false), ("", "", false),
    ])
    func sayingItAgainNeedsNearlyTheSameWords(first: String, second: String, isSame: Bool) {
        #expect(SpokenWords.isNearlySame(first, second) == isSame)
    }

    @Test func ordinaryTalkNeverMakesACard() {
        var feedback = SpeechFeedback(rules: rules)
        for (index, text) in ["pass me the salt", "how was school", "we have to call Tom", "it rains"].enumerated() {
            #expect(say(text, at: Double(index) * 4, &feedback) == nil)
        }
    }

    @Test func aSentenceSaidAgainMakesACardOnlyWithin20Seconds() {
        var feedback = SpeechFeedback(rules: rules)
        say("turn the lights off", at: 0, &feedback)
        #expect(say("turn the lights off", at: 20, &feedback) == nil)
        #expect(say("turn the lights off", at: 39, &feedback)?.kind == .wasGalliumMeant)
    }

    @Test func peopleWhoTalkRepeatThemselvesToo() {
        var feedback = SpeechFeedback(rules: rules)
        for (index, text) in ["pass me the salt", "how was school", "it was fine"].enumerated() {
            say(text, at: Double(index) * 3, &feedback)
        }
        say("eat your soup", at: 10, &feedback)
        #expect(say("eat your soup", at: 13, &feedback) == nil)
        // Being called is another matter.
        #expect(say("Gallium, turn the lights off", at: 16, &feedback) != nil)
    }

    // MARK: How often

    @Test func ignoredCardsMakeTheNextOneWaitLonger() {
        var feedback = SpeechFeedback(rules: rules)
        var shown: [Double] = []
        // Somebody talks about Gallium for two hours, every ten seconds.
        for second in stride(from: 0.0, to: 7200, by: 10) {
            let before = feedback.notice?.id
            if let card = say("Gallium is great", at: second, &feedback), card.id != before { shown.append(second) }
        }
        #expect(shown.count <= 10, "\(shown)")
        let gaps = zip(shown.dropFirst(), shown).map { $0 - $1 }
        #expect(gaps.first == 40)
        #expect(gaps == gaps.sorted())
        #expect(gaps.allSatisfy { $0 <= 1810 })
    }

    @Test func aCardThatHelpedMakesNobodyWait() throws {
        var feedback = SpeechFeedback(rules: rules)
        let first = try #require(say("Gallium, open Notes", at: 0, &feedback))
        #expect(feedback.claim(first.id, at: start + .seconds(1)) != nil)
        let second = try #require(say("Gallium, open Mail", at: 20, &feedback))
        feedback.close(second.id)
        // They said it again, and it worked.
        feedback.wasTaken(at: start + .seconds(25))
        #expect(say("Gallium, open Safari", at: 41, &feedback) != nil)
    }

    @Test func thereIsOneCardAtATime() throws {
        var feedback = SpeechFeedback(rules: rules)
        let card = try #require(say("Gallium, open Notes", at: 0, &feedback))
        feedback.wasNotJudged(.noKey, isUser: true, at: start + .seconds(1))
        #expect(say("Gallium, open Mail", at: 2, &feedback) == card)
        #expect(feedback.claim(card.id, at: start + .seconds(3))?.text == "Gallium, open Notes")
    }

    // MARK: The words

    @Test func theWordsComeOutOnceAndOnlyForTheirCard() throws {
        var feedback = SpeechFeedback(rules: rules)
        let card = try #require(say("Gallium, open Notes", at: 0, &feedback))
        #expect(feedback.claim(UUID(), at: start) == nil)
        #expect(feedback.notice == card)
        #expect(feedback.claim(card.id, at: start)?.text == "Gallium, open Notes")
        #expect(feedback.claim(card.id, at: start) == nil)
        #expect(feedback.notice == nil && !feedback.isHoldingWords)
    }

    @Test func noForgetsThemAtOnce() throws {
        var feedback = SpeechFeedback(rules: rules)
        let card = try #require(say("Gallium, open Notes", at: 0, &feedback))
        feedback.close(card.id)
        #expect(feedback.notice == nil && !feedback.isHoldingWords)
    }

    /// Counted from the last word, not from the card.
    @Test func nothingIsKeptLongerThan20Seconds() throws {
        var feedback = SpeechFeedback(rules: rules)
        let late = start + .seconds(5)
        feedback.wasNotMeant(KeptSpeech(text: "Gallium, open Notes", language: nil, saidAt: start), at: late)
        let card = try #require(feedback.notice)
        #expect(feedback.nextExpiry == start + .seconds(20))
        #expect(feedback.claim(card.id, at: start + .seconds(20)) == nil, "too late, even if nobody cleaned up")
        #expect(!feedback.isHoldingWords)

        say("how was school", at: 30, &feedback)
        #expect(feedback.isHoldingWords)
        feedback.forgetOld(at: start + .seconds(50))
        #expect(!feedback.isHoldingWords && feedback.nextExpiry == nil)
        feedback.wasNotMeant(KeptSpeech(text: "Gallium, hello", language: nil, saidAt: start), at: start + .seconds(60))
        #expect(!feedback.isHoldingWords && feedback.notice == nil)
    }

    @Test func printingNeverShowsAWord() {
        var feedback = SpeechFeedback(rules: rules)
        say("Gallium, secret", at: 0, &feedback)
        say("another secret", at: 1, &feedback)
        let speech = KeptSpeech(text: "secret", language: nil, saidAt: start)
        var dumped = ""
        dump(feedback, to: &dumped)
        dump(speech, to: &dumped)
        for text in [dumped, "\(feedback)", String(reflecting: feedback), "\(speech)", String(reflecting: [speech])] {
            #expect(!text.contains("secret"))
        }
    }

    // MARK: Nobody can judge

    @Test func aMissingKeyIsSaidOnceUntilItChanges() throws {
        var feedback = SpeechFeedback(rules: rules)
        feedback.wasNotJudged(.noKey, isUser: false, at: start)
        #expect(feedback.notice == nil, "a video")
        feedback.wasNotJudged(.noKey, isUser: true, at: start)
        #expect(feedback.notice?.kind == .noKey)
        #expect(feedback.nextExpiry == nil, "stays until it is closed")
        feedback.close(try #require(feedback.notice).id)
        for hour in 1...8 {
            feedback.wasNotJudged(.noKey, isUser: true, at: start + .seconds(3600 * hour))
            #expect(feedback.notice == nil)
        }
        feedback.wasJudged()
        feedback.wasNotJudged(.noKey, isUser: true, at: start + .seconds(40_000))
        #expect(feedback.notice?.kind == .noKey)
        feedback.wasJudged()
        #expect(feedback.notice == nil, "it works again")
    }

    @Test func anOutageIsSaidOnceAndNotForOneSlowAnswer() {
        var feedback = SpeechFeedback(rules: rules)
        var cards: Set<UUID> = []
        func fail(_ seconds: Double, _ feedback: inout SpeechFeedback) {
            feedback.forgetOld(at: start + .seconds(seconds))
            feedback.wasNotJudged(.unreachable, isUser: true, at: start + .seconds(seconds))
            if let card = feedback.notice { cards.insert(card.id) }
        }
        fail(0, &feedback)
        feedback.wasJudged()
        fail(5, &feedback)
        #expect(cards.isEmpty)
        fail(10, &feedback)
        #expect(feedback.notice?.kind == .unreachable)
        feedback.forgetOld(at: start + .seconds(30))
        #expect(feedback.notice == nil, "goes away by itself")
        // A shaky network for the next nine minutes.
        for second in stride(from: 40.0, to: 580, by: 30) {
            fail(second, &feedback)
            fail(second + 5, &feedback)
            feedback.wasJudged()
        }
        #expect(cards.count == 1)
    }

    // MARK: The voiceprint

    @Test func teachingIsOfferedOnceForAWeakVoiceprint() throws {
        var feedback = SpeechFeedback(rules: rules)
        for _ in 0..<9 { feedback.wasMeant(isVoiceUnsure: true) }
        #expect(feedback.notice == nil, "the voiceprint is new and from this microphone")
        feedback.setVoiceprint(isWeak: true)
        for isUnsure in [true, false, true, false, false, true] { feedback.wasMeant(isVoiceUnsure: isUnsure) }
        #expect(feedback.notice == nil, "2 of the last 5")
        feedback.wasMeant(isVoiceUnsure: true)
        feedback.wasMeant(isVoiceUnsure: true)
        #expect(feedback.notice?.kind == .teachVoice)
        feedback.close(try #require(feedback.notice).id)
        for _ in 0..<9 { feedback.wasMeant(isVoiceUnsure: true) }
        #expect(feedback.notice == nil)
    }

    @Test func aNewVoiceprintEndsTheOffer() {
        var feedback = SpeechFeedback(rules: rules)
        feedback.setVoiceprint(isWeak: true)
        for _ in 0..<3 { feedback.wasMeant(isVoiceUnsure: true) }
        #expect(feedback.notice?.kind == .teachVoice)
        feedback.setVoiceprint(isWeak: false)
        #expect(feedback.notice == nil)
    }
}
