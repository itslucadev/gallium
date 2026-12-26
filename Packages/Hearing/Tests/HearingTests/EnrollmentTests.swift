import Foundation
import Hearing
import Testing

@testable import HearingLive

@Suite struct EnrollmentTests {
    private let english = Locale.Language(identifier: "en")

    /// Reads one sentence after each request; `voices` says how, one entry per request.
    private func enroll(
        _ hearing: LiveHearing, _ audio: FakeAudioSystem, reading voices: [[Float]]
    ) async throws -> [EnrollmentEvent] {
        var events: [EnrollmentEvent] = []
        var voices = voices[...]
        for try await event in hearing.enroll(in: english) {
            events.append(event)
            if case .read = event, let voice = voices.popFirst() {
                audio.hear(silence(0.5) + voice + silence(1.8))
            }
        }
        return events
    }

    @Test func learnsAVoiceInSixSentences() async throws {
        let audio = FakeAudioSystem()
        let store = FakeVoiceprintStore()
        let hearing = LiveHearing(
            mode: .always, audio: audio, models: FakeModels(), voiceprints: store, rules: HearingRules())
        let good = tone(.user, 4)
        let events = try await enroll(
            hearing, audio,
            reading: [
                tone(.user, 1), good, tone(.user, 4, level: 1.2).map { min(max($0, -1), 1) }, good,
                tone(.stranger, 4), good, good, good, good,
            ])

        let hints = events.compactMap { if case .tryAgain(let hint) = $0 { hint } else { nil } }
        #expect(hints == [.tooShort, .tooLoud, .anotherVoice])
        #expect(events.last == .finished(builtIn))
        #expect(try await hearing.enrolledMicrophones() == [builtIn])
        #expect(audio.open.isEmpty)
        #expect(hearing.snapshot.value.voiceID == .enrolled)
        let direction = try #require(try store.load().first?.direction)
        #expect(Voiceprint.similarity(direction, [1, 0]) > 0.95)

        // One per microphone, and again replaces it.
        audio.change { $0.microphone = headset }
        _ = try await enroll(hearing, audio, reading: Array(repeating: good, count: 6))
        _ = try await enroll(hearing, audio, reading: Array(repeating: good, count: 6))
        #expect(Set(try await hearing.enrolledMicrophones()) == [builtIn, headset])

        try await hearing.forgetVoice(for: headset)
        #expect(try await hearing.enrolledMicrophones() == [builtIn])
        try await hearing.forgetVoice(for: nil)
        #expect(try store.load().isEmpty)
        #expect(hearing.snapshot.value.voiceID == .everyVoice)
    }

    @Test func showsThatItHearsAndHowFarTheSentenceIs() async throws {
        let audio = FakeAudioSystem()
        let models = FakeModels(text: "Open my calendar and move")
        let hearing = LiveHearing(
            mode: .always, audio: audio, models: models, voiceprints: FakeVoiceprintStore(), rules: HearingRules())
        var isRead = false
        var seen: [EnrollmentEvent] = []
        for try await event in hearing.enroll(in: english) {
            if case .read = event, !isRead {
                isRead = true
                audio.hear(silence(0.5) + tone(.user, 3))
            }
            guard case .hearing(let isSpeaking, let words) = event else { continue }
            seen.append(event)
            // The sentence is not over yet, so all of this was live.
            if isSpeaking, words == 5 { break }
        }
        #expect(seen.first == .hearing(isSpeaking: true, words: 0))
        #expect(seen.last == .hearing(isSpeaking: true, words: 5))
    }

    @Test func findsThePlaceInTheSentence() {
        let sentence = "Morgens öffne ich gern das Fenster und höre eine Weile den Vögeln zu."
        func words(_ text: String) -> Int { SentenceFollower.wordsRead(of: sentence, in: text) }
        #expect(words("") == 0)
        #expect(words("morgens offne ich") == 3)
        #expect(words("Morgens öffnet ich gerne das Fenster") == 6, "other endings and a misheard word")
        #expect(words("Morgens öffne ich gern das Fenster und höre eine Weile den Vögeln zu.") == 13)
        #expect(words("etwas ganz anderes") == 0)
    }

    @Test func startsOverWhenTheFirstSentenceWasSomeoneElse() async throws {
        let audio = FakeAudioSystem()
        let store = FakeVoiceprintStore()
        let hearing = LiveHearing(
            mode: .always, audio: audio, models: FakeModels(), voiceprints: store, rules: HearingRules())
        _ = try await enroll(
            hearing, audio, reading: [tone(.stranger, 4)] + Array(repeating: tone(.user, 4), count: 8))
        let direction = try #require(try store.load().first?.direction)
        #expect(Voiceprint.similarity(direction, [1, 0]) > 0.95)
    }

    /// What was asked for: each sentence with its number and the count, and where a language began.
    private func asked(_ events: [EnrollmentEvent]) -> [String] {
        events.compactMap { event in
            switch event {
            case .language(let language, let canSkip):
                "\(language.minimalIdentifier)\(canSkip ? " may be skipped" : "")"
            case .read(_, let number, let count): "\(number)/\(count)"
            default: nil
            }
        }
    }

    /// Reads well, except that it skips the language when this many sentences were read.
    private func enroll(first: String, skipping skipped: String, after read: Int) async throws -> [EnrollmentEvent] {
        let audio = FakeAudioSystem()
        let store = FakeVoiceprintStore()
        let hearing = LiveHearing(
            mode: .always, audio: audio, models: FakeModels(), voiceprints: store, rules: HearingRules())
        var events: [EnrollmentEvent] = []
        for try await event in hearing.enroll(in: Locale.Language(identifier: first)) {
            events.append(event)
            guard case .read(_, let number, let count) = event else { continue }
            if number == read + 1, count == 6 {
                await hearing.skipSentences(in: Locale.Language(identifier: skipped))
                audio.hear(silence(0.1))
            } else {
                audio.hear(silence(0.5) + tone(.user, 4) + silence(1.8))
            }
        }
        #expect(events.last == .finished(builtIn))
        #expect(try store.load().count == 1)
        return events
    }

    @Test func readsBothLanguagesWithThatOfTheInterfaceFirst() async throws {
        for (first, order) in [("de", ["de", "en"]), ("en", ["en", "de"]), ("fr", ["en", "de"])] {
            let audio = FakeAudioSystem()
            let hearing = LiveHearing(
                mode: .always, audio: audio, models: FakeModels(), voiceprints: FakeVoiceprintStore(),
                rules: HearingRules())
            var events: [EnrollmentEvent] = []
            for try await event in hearing.enroll(in: Locale.Language(identifier: first)) {
                events.append(event)
                if case .read = event { audio.hear(silence(0.5) + tone(.user, 4) + silence(1.8)) }
            }
            #expect(
                asked(events) == [
                    "\(order[0]) may be skipped", "1/6", "2/6", "3/6", "\(order[1]) may be skipped", "4/6", "5/6",
                    "6/6",
                ])
            let read = events.compactMap { if case .read(let sentence, _, _) = $0 { sentence } else { nil } }
            #expect(read == order.flatMap { EnrollmentSentences.all(in: Locale.Language(identifier: $0)) })
        }
    }

    @Test func oneLanguageMayBeSkipped() async throws {
        #expect(
            asked(try await enroll(first: "de", skipping: "en", after: 3))
                == ["de may be skipped", "1/6", "2/6", "3/6", "en may be skipped", "4/6"])
        #expect(
            asked(try await enroll(first: "de", skipping: "en", after: 4)).suffix(3)
                == ["en may be skipped", "4/6", "5/6"], "What was read of it still counts")
        #expect(
            asked(try await enroll(first: "en", skipping: "en", after: 0))
                == ["en may be skipped", "1/6", "de", "1/3", "2/3", "3/3"])
        #expect(
            asked(try await enroll(first: "en", skipping: "en", after: 1))
                == ["en may be skipped", "1/6", "2/6", "de", "2/4", "3/4", "4/4"])
    }

    @Test func neverSkipsBothOrAnotherLanguageThanTheOneBeingRead() {
        let (german, english) = (Locale.Language(identifier: "de"), Locale.Language(identifier: "en"))
        var plan = EnrollmentPlan(first: german)
        // Too late: the last German sentence was just accepted.
        #expect(!plan.skip(german, read: 3) && plan.sentences.count == 6 && plan.canSkip)
        #expect(!plan.skip(english, read: 1) && plan.sentences.count == 6)
        #expect(plan.skip(german, read: 0) && plan.sentences.map(\.language) == [english, english, english])
        #expect(!plan.skip(english, read: 0) && plan.sentences.count == 3 && !plan.canSkip)
    }

    @Test func hintsForAQuietVoiceANoisyRoomAndSilence() {
        func outcome(_ blocks: [(Float, Float)]) -> SentenceCheck.Outcome? {
            var check = SentenceCheck(rules: HearingRules())
            for (level, probability) in blocks {
                let block = HeardBlock(
                    audio: tone(.user, 0.256, level: level), speechProbability: probability, began: .now, ended: .now,
                    end: 0, hasReference: false)
                if let outcome = check.add(block) { return outcome }
            }
            return nil
        }
        let pause = [(Float, Float)](repeating: (0.0001, 0), count: 6)
        #expect(outcome(Array(repeating: (0.002, 1), count: 12) + pause) == .failed(.tooQuiet))
        #expect(
            outcome(
                Array(repeating: (0.1, 0), count: 6) + Array(repeating: (0.2, 1), count: 12)
                    + Array(repeating: (0.1, 0), count: 6)) == .failed(.tooNoisy))
        #expect(outcome(Array(repeating: (0.0001, 0), count: 60)) == .failed(.nothingHeard))
    }

    @Test func alwaysOnPausesMeanwhileAndGoesOnWithTheNewVoice() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        let events = try await enroll(ears.hearing, ears.audio, reading: Array(repeating: tone(.user, 4), count: 6))
        #expect(events.last == .finished(builtIn))
        #expect(ears.finals.isEmpty)
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.stranger, 4) + silence(1.5))
        try await until { ears.snapshot.lastSpeech?.voice == .rejected }
    }

    @Test func cancellingAndStoppingCloseTheMicrophone() async throws {
        let ears = Ears(.whileKeyHeld)
        let enrollment = Task { for try await _ in ears.hearing.enroll(in: english) {} }
        try await until { ears.audio.open.count == 1 }
        enrollment.cancel()
        try await until { ears.audio.open.isEmpty }

        try await until { await !ears.hearing.isEnrolling }
        let second = Task { for try await _ in ears.hearing.enroll(in: english) {} }
        try await until { ears.audio.open.count == 1 }
        await ears.hearing.stop()
        #expect(ears.audio.open.isEmpty)
        try await second.value
        #expect(try await ears.hearing.enrolledMicrophones().isEmpty)
    }

    @Test func textsExistInBothLanguages() {
        let german = EnrollmentSentences.all(in: Locale.Language(identifier: "de-AT"))
        let english = EnrollmentSentences.all(in: Locale.Language(identifier: "fr"))
        #expect(german.count == 3 && english.count == 3)
        #expect(Set(german + english).count == 6)
        #expect((german + english).allSatisfy { !$0.contains("enrollment.") })

        var resources = EnrollmentHint.allCases.map(\.text)
        resources += [ListeningPause.call, .dictation, .noMicrophone, .asleep].map(\.text)
        resources += [VoiceIDState.everyVoice, .enrolled, .enrolledElsewhere].map(\.text)
        resources += [EchoHandling.noSystemAudio.explanation].compactMap(\.self)
        for var resource in resources {
            resource.locale = Locale(identifier: "de")
            let german = String(localized: resource)
            resource.locale = Locale(identifier: "en")
            #expect(german != String(localized: resource) && german != resource.key)
        }
    }
}
