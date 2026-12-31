import Core
import Foundation
import Hearing
import Testing

@testable import HearingLive

@Suite struct TalkKeyTests {
    @Test func opensTheMicrophoneOnlyWhileTheKeyIsDown() async throws {
        let ears = Ears(.whileKeyHeld)
        await ears.start()
        try await until { ears.events == [.ready] }
        #expect(ears.audio.captures.isEmpty)

        await ears.hearing.talk(true)
        try await until { !ears.audio.open.isEmpty }
        // Three seconds of thinking in the middle of the sentence.
        ears.audio.hear(tone(.user, 1) + silence(3) + tone(.user, 1))
        try await ears.processed(5)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 && ears.audio.open.isEmpty }

        #expect(ears.events.filter { $0 == .speechStarted }.count == 1)
        #expect(Set(ears.utterances.map(\.id)).count == 1)
        #expect(ears.finals[0].voice == .notChecked)
        #expect(ears.audio.captures.allSatisfy { !$0.hasReference })
        #expect(!ears.snapshot.isMicrophoneOpen)
        // Neither echo cancelling nor voice ID is needed.
        #expect(ears.models.calls.loaded.withLock { $0 } == [[.detector, .recognizer]])
    }

    @Test func aKeyWithoutSpeechSaysNothing() async throws {
        let ears = Ears(.whileKeyHeld)
        await ears.start()
        await ears.hearing.talk(true)
        try await until { ears.audio.open.isEmpty == false }
        ears.audio.hear(silence(2))
        try await ears.processed(2)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.audio.open.isEmpty }
        #expect(ears.events == [.ready])
        #expect(ears.models.calls.recognized.withLock { $0 }.isEmpty)
    }

    @Test func aKeyTappedBeforeAnyAudioClosesTheMicrophone() async throws {
        let ears = Ears(.whileKeyHeld)
        await ears.start()
        await ears.hearing.talk(true)
        await ears.hearing.talk(false)
        try await until { ears.audio.captures.count <= 1 && ears.audio.open.isEmpty && ears.events == [.ready] }
        #expect(!ears.snapshot.isMicrophoneOpen)
    }

    @Test func duringAlwaysOnTheKeyMeansGallium() async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        await ears.hearing.talk(true)
        ears.audio.hear(tone(.stranger, 4) + silence(2) + tone(.stranger, 1))
        try await ears.processed(7)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .notChecked)
        #expect(ears.audio.open.count == 1)
    }
}

/// The microphone is switched off. Only the held key opens it, and nothing may leave it open.
@Suite struct MicrophoneSwitchTests {
    private func ears(_ mode: ListeningMode, audio: FakeAudioSystem = FakeAudioSystem()) async throws -> Ears {
        let ears = Ears(mode, audio: audio)
        await ears.hearing.setMicrophone(isOff: true)
        await ears.start()
        try await until { ears.events == [.ready] }
        return ears
    }

    /// Everything sent so far is handled, and another situation came, with which a closed microphone could open again.
    private func settle(_ ears: Ears) async throws {
        for _ in 0..<3 {
            ears.audio.change(after: 1)
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    @Test(arguments: ListeningMode.allCases)
    func theKeyOpensItOnlyWhileHeld(_ mode: ListeningMode) async throws {
        let ears = try await ears(mode, audio: FakeAudioSystem(playing: true))
        try await settle(ears)
        #expect(ears.audio.captures.isEmpty)

        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.stranger, 1))
        try await ears.processed(1)
        #expect(ears.snapshot.isMicrophoneOpen)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 && ears.audio.open.isEmpty }
        #expect(ears.finals[0].voice == .notChecked)

        try await settle(ears)
        #expect(ears.audio.captures.map(\.hasReference) == [false])
        #expect(!ears.snapshot.isMicrophoneOpen)
    }

    @Test(arguments: ListeningMode.allCases)
    func switchingOffWhileTheKeyIsDownClosesItAtOnce(_ mode: ListeningMode) async throws {
        let ears = Ears(mode)
        await ears.start()
        try await until { ears.events == [.ready] }
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 1))
        try await ears.processed(1)
        await ears.hearing.setMicrophone(isOff: true)
        #expect(ears.audio.open.isEmpty)
        #expect(!ears.snapshot.isMicrophoneOpen)
        try await settle(ears)
        #expect(ears.audio.open.isEmpty)

        await ears.hearing.talk(false)
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        await ears.hearing.talk(false)
        try await until { ears.audio.open.isEmpty }
    }

    @Test func switchingOnWhileTheKeyIsDownGoesBackToTheMode() async throws {
        let ears = try await ears(.always)
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        await ears.hearing.setMicrophone(isOff: false)
        ears.audio.hear(tone(.user, 1))
        try await ears.processed(1)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 }
        try await settle(ears)
        #expect(ears.audio.open.count == 1)
        #expect(ears.models.calls.loaded.withLock { $0.count } == 1)
    }

    @Test func aKeyLetGoWhileTheModelsLoadOpensNothing() async throws {
        let models = SlowModels()
        let ears = Ears(.always, source: models)
        await ears.hearing.setMicrophone(isOff: true)
        await ears.start()
        try await until { await models.isAsked }
        await ears.hearing.talk(true)
        await ears.hearing.talk(false)
        await models.finish()
        try await until { ears.events == [.ready] }
        try await settle(ears)
        #expect(ears.audio.captures.isEmpty)
    }

    @Test func aKeyStillDownWhenTheModelsAreLoadedCounts() async throws {
        let models = SlowModels()
        let ears = Ears(.always, source: models)
        await ears.hearing.setMicrophone(isOff: true)
        await ears.start()
        await ears.hearing.talk(true)
        await models.finish()
        try await until { ears.audio.open.count == 1 }
        await ears.hearing.talk(false)
        try await until { ears.audio.open.isEmpty }
    }

    /// The key vouches only for what is said while it is held.
    @Test(arguments: [(Float(0), VoiceMatch.rejected), (0.09, .tooShort)])
    func whatAnotherVoiceSaidBeforeTheKeyIsNotTrusted(likeTheUser: Float, voice: VoiceMatch) async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        ears.audio.hear(zip(tone(.stranger, 3.2), tone(.user, 3.2, level: likeTheUser)).map { $0 + $1 })
        try await ears.processed(3.2)
        await ears.hearing.talk(true)
        ears.audio.hear(tone(.user, 1.6))
        try await ears.processed(4.8)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 2 }
        #expect(ears.finals.map(\.voice) == [voice, .notChecked])
        let held = ears.finals[1]
        #expect(try #require(held.began).duration(to: try #require(held.ended)) < .seconds(1.8))
    }

    /// The user often presses the key a little late.
    @Test func whatTheUserSaidBeforeTheKeyStaysInTheSentence() async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        ears.audio.hear(tone(.user, 1.6))
        try await ears.processed(1.6)
        await ears.hearing.talk(true)
        ears.audio.hear(tone(.user, 1.6))
        try await ears.processed(3.2)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .notChecked)
    }

    @Test func quickPressesEndWithAClosedMicrophone() async throws {
        let ears = try await ears(.always)
        for _ in 0..<20 {
            await ears.hearing.talk(true)
            await ears.hearing.talk(false)
        }
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 0.5))
        try await ears.processed(0.5)
        // Down again before the end of the last word: one utterance.
        await ears.hearing.talk(false)
        await ears.hearing.talk(true)
        ears.audio.hear(tone(.user, 1))
        try await ears.processed(1.5)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 && ears.audio.open.isEmpty }
        try await settle(ears)
        #expect(ears.audio.open.isEmpty)
    }

    /// Nobody sees the key go up while the Mac sleeps.
    @Test func sleepEndsTheHold() async throws {
        let ears = try await ears(.always)
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        ears.audio.change { $0.isAsleep = true }
        try await until { ears.audio.open.isEmpty }
        ears.audio.change(after: 3_600) { $0.isAsleep = false }
        try await settle(ears)
        #expect(ears.audio.open.isEmpty)
        #expect(ears.audio.captures.count == 1)
    }

    /// The end of the last word never comes from a microphone that delivers nothing any more.
    @Test func aStuckMicrophoneIsNotOpenedAgainAfterTheKey() async throws {
        let ears = try await ears(.always)
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 1))
        try await ears.processed(1)
        await ears.hearing.talk(false)
        ears.audio.change(after: 4)
        try await until { ears.audio.open.isEmpty }
        try await settle(ears)
        #expect(ears.audio.captures.count == 1)
    }

    /// The others in a call must not hear Gallium, whether or not it listens.
    @Test func aCallIsStillNoticed() async throws {
        let ears = try await ears(.always)
        ears.audio.change {
            $0.processes = [AudioProcess(bundleID: "app.phone", usesMicrophone: true, playsSound: true)]
        }
        ears.audio.change(after: 4)
        try await until { ears.snapshot.pause == .call }
        await ears.hearing.talk(true)
        try await until { ears.audio.open.count == 1 }
        await ears.hearing.talk(false)
        try await until { ears.audio.open.isEmpty }
    }
}

@Suite struct AlwaysOnTests {
    @Test func deliversPartialAndFinalTextWithTimes() async throws {
        let ears = Ears(.always, models: FakeModels(text: "Öffne bitte den Kalender für morgen"))
        try await ears.listen()
        let start = ears.audio.now
        ears.audio.hear(silence(2.048) + tone(.user, 2.048) + silence(1.5))
        try await until { ears.finals.count == 1 }

        let final = ears.finals[0]
        #expect(final.language?.languageCode?.identifier == "de")
        let began = try #require(final.began)
        let ended = try #require(final.ended)
        #expect(abs(start.duration(to: began) / .seconds(1) - 2.048) < 0.01)
        #expect(abs(start.duration(to: ended) / .seconds(1) - 4.096) < 0.01)
        #expect(ears.events.first == .ready)
        #expect(ears.events.dropFirst().first == .speechStarted)
        #expect(ears.utterances.allSatisfy { $0.id == final.id })
        #expect(ears.snapshot.lastSpeech == SpeechSummary(began: began, ended: ended, voice: .notChecked))
        // Half a second before the first word, the words, and a little after them: as much as shows that it is a pause.
        let longest = try #require(ears.models.calls.recognized.withLock { $0.max() })
        #expect(longest > 2.548 + 0.1 && longest < 2.548 + 0.4)
    }

    @Test func silenceCallsNoModel() async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        ears.audio.hear(silence(60))
        ears.audio.hear(tone(.user, 1) + silence(1))
        try await until { ears.finals.count == 1 }
        #expect(ears.models.calls.recognized.withLock { $0.allSatisfy { $0 < 3 } })
        #expect(ears.events.filter { $0 == .speechStarted }.count == 1)
    }

    @Test func endlessTalkIsCutIntoUtterances() async throws {
        var rules = HearingRules()
        rules.longestSpeech = 5 * HearingRules.sampleRate
        let ears = Ears(.always, rules: rules)
        try await ears.listen()
        ears.audio.hear(tone(.user, 12) + silence(1))
        try await until { ears.finals.count == 3 }
        #expect(ears.events.filter { $0 == .speechStarted }.count == 3)
    }

    @Test func stoppingReleasesEverythingAtOnce() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(tone(.user, 2))
        try await until { ears.events.contains(.speechStarted) }
        await ears.hearing.stop()
        #expect(ears.audio.open.isEmpty)
        #expect(!ears.snapshot.isMicrophoneOpen)
        try await until { ears.isEnded }
        #expect(ears.error == nil)
        #expect(ears.finals.isEmpty)

        // And it can begin again.
        try await ears.listen()
        ears.audio.hear(tone(.user, 1) + silence(1))
        try await until { ears.finals.count == 1 }
    }

    @Test func stoppingRightAfterStartingOpensNothing() async throws {
        let ears = Ears(.always)
        for _ in 0..<20 {
            await ears.start()
            await ears.hearing.stop()
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(ears.audio.open.isEmpty)
        #expect(!ears.snapshot.isMicrophoneOpen)
    }

    @Test func tellsWhatIsMissing() async throws {
        let denied = Ears(.always)
        denied.audio.deny()
        await denied.start()
        try await until { denied.isEnded }
        #expect(denied.error as? Problem == .permissionMissing(.microphone))

        let offline = Ears(.always, models: FakeModels(problem: Problem.offline, progress: [0.2, 0.4]))
        await offline.start()
        try await until { offline.isEnded }
        #expect(offline.error as? Problem == .offline)
        #expect(offline.events == [.preparing(progress: 0.2), .preparing(progress: 0.4)])
        #expect(offline.audio.captures.isEmpty)
    }

    @Test func theModeCanChangeWhileListening() async throws {
        let ears = Ears(.whileKeyHeld)
        await ears.start()
        try await until { ears.events == [.ready] }
        await ears.hearing.setMode(.always)
        try await until { ears.audio.open.count == 1 }
        #expect(ears.models.calls.loaded.withLock { $0.last } == [.detector, .recognizer, .canceller])
        await ears.hearing.setMode(.whileKeyHeld)
        #expect(ears.audio.open.isEmpty)
    }

    @Test func reportsTheLevelForTheOrb() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        let levels = ears.hearing.levels()
        ears.audio.hear(tone(.user, 1))
        var loudest: Float = 0
        for await level in levels {
            loudest = max(loudest, level)
            if loudest > 0.5 { break }
        }
        #expect(loudest <= 1)
        await ears.hearing.stop()
        #expect(ears.hearing.level.value == 0)
    }
}

@Suite struct VoiceIDTests {
    /// The voice is information. What it may do is decided later.
    @Test func everyVoiceIsPassedOnWithItsMatch() async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        ears.audio.hear(tone(.stranger, 5) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .rejected)
        #expect(ears.snapshot.lastSpeech?.voice == .rejected)
        #expect(!ears.events.contains(.speechDiscarded))

        ears.audio.hear(tone(.user, 4) + silence(1.5))
        try await until { ears.finals.count == 2 }
        #expect(ears.finals[1].voice == .confirmed)
        #expect(ears.snapshot.voiceID == .enrolled)
    }

    @Test func shortSpeechIsPassedOnHoweverItMatches() async throws {
        let ears = Ears(.always, voiceprints: .user())
        try await ears.listen()
        ears.audio.hear(tone(.stranger, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        ears.audio.hear(tone(.unclear, 1) + silence(1.5))
        try await until { ears.finals.count == 2 }
        // The same voice can be told once there is enough of it.
        ears.audio.hear(tone(.unclear, 4) + silence(1.5))
        try await until { ears.finals.count == 3 }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 4 }
        #expect(ears.finals.map(\.voice) == [.rejected, .tooShort, .rejected, .confirmed])
    }

    @Test func withoutAVoiceprintEveryoneIsAccepted() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(tone(.stranger, 4) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .notChecked)
        #expect(ears.snapshot.voiceID == .everyVoice)
        #expect(ears.models.calls.embedded.withLock { $0 } == 0)
    }

    @Test func anotherMicrophoneConfirmsNobodyElse() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(microphone: headset), voiceprints: .user(on: builtIn))
        try await ears.listen()
        #expect(ears.snapshot.voiceID == .enrolledElsewhere)
        ears.audio.hear(tone(.stranger, 4) + silence(1.5))
        try await until { ears.finals.count == 1 }
        ears.audio.hear(tone(.user, 4) + silence(1.5))
        try await until { ears.finals.count == 2 }
        #expect(ears.finals.map(\.voice) == [.rejected, .confirmed])
    }
}

@Suite struct EchoHandlingTests {
    @Test(arguments: [Duration.zero, .milliseconds(20)])
    func hearsTheUserOverTheSoundOfTheMac(delay: Duration) async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true), models: FakeModels(delay: delay))
        try await ears.listen()
        try await until { ears.snapshot.echo == .cancelling }
        #expect(ears.audio.open.map(\.hasReference) == [true])

        let start = ears.audio.now
        let video = tone(.stranger, 8)
        ears.audio.hear(video, played: video)
        let both = zip(tone(.user, 2) + silence(2), tone(.stranger, 4)).map(+)
        ears.audio.hear(both, played: tone(.stranger, 4))
        // All of it, so that a second detection can not come after the check.
        try await ears.processed(12)
        try await until { ears.finals.count == 1 }
        #expect(ears.events.filter { $0 == .speechStarted }.count == 1)
        // The user and not the video.
        let began = try #require(ears.finals.first?.began)
        #expect(abs(start.duration(to: began) / .seconds(1) - 8) < 0.3)
    }

    @Test(arguments: [Duration.zero, .milliseconds(20)])
    func recordsTheSoundOfTheMacOnlyWhileItPlaysOnSpeakers(delay: Duration) async throws {
        let ears = Ears(.always, models: FakeModels(delay: delay))
        try await ears.listen()
        ears.audio.hear(tone(.user, 1))
        ears.audio.play(true, headphones: true)
        ears.audio.change(after: 0.1)
        ears.audio.hear(tone(.user, 0.5))
        try await ears.processed(1.5)
        #expect(ears.audio.captures.map(\.hasReference) == [false])

        ears.audio.play(true)
        try await until { ears.audio.captures.count == 2 }
        // Both are open until the new one delivers, so nobody is cut off.
        ears.audio.hear(tone(.user, 0.5) + silence(1.5))
        try await until { ears.audio.open.map(\.hasReference) == [true] }
        try await until { ears.finals.count == 1 }
        #expect(ears.events.filter { $0 == .speechStarted }.count == 1)
        // Two seconds were said and none of it is missing. Less than 20 ms may be there twice, like the jitter of clocks.
        try await ears.processed(3.5)
        let position = try #require(await ears.hearing.chain?.position)
        #expect((56_000...56_320).contains(position))
        let said = try #require(ears.finals.first.flatMap { final in final.began?.duration(to: final.ended ?? .now) })
        #expect(abs(said / .seconds(1) - 2) < 0.3)

        ears.audio.play(false)
        ears.audio.hear(silence(6))
        ears.audio.change()
        try await until { ears.audio.captures.count == 3 }
        ears.audio.hear(silence(0.1))
        try await until { ears.audio.open.map(\.hasReference) == [false] }
        #expect(ears.snapshot.echo == .notNeeded)
    }

    @Test func withoutSystemAudioOnlyAConfirmedVoiceCounts() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true), voiceprints: .user())
        ears.audio.forbidTap()
        try await ears.listen()
        try await until { ears.snapshot.echo == .noSystemAudio }
        ears.audio.hear(tone(.stranger, 4) + silence(1.5))
        try await until { ears.snapshot.lastSpeech?.voice == .rejected }
        ears.audio.hear(tone(.unclear, 1) + silence(1.5))
        try await until { ears.snapshot.lastSpeech?.voice == .tooShort }
        #expect(ears.events == [.ready])
        ears.audio.hear(tone(.user, 4) + silence(1.5))
        try await until { ears.finals.count == 1 }

        // As soon as the Mac is quiet, everything counts again.
        ears.audio.play(false)
        try await until { ears.snapshot.echo == .notNeeded }
        ears.audio.hear(tone(.unclear, 1) + silence(1.5))
        try await until { ears.finals.count == 2 }
    }

    /// The video is taken out of the microphone, the person is not.
    @Test func aPersonSpeakingOverAVideoIsPassedOnAndTheVideoIsNot() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true), voiceprints: .user())
        try await ears.listen()
        try await until { ears.snapshot.echo == .cancelling }
        let video = tone(.unclear, 8)
        ears.audio.hear(video, played: video)
        try await ears.processed(8)
        #expect(ears.events == [.ready])
        let both = zip(tone(.stranger, 4) + silence(2), tone(.unclear, 6)).map(+)
        ears.audio.hear(both, played: tone(.unclear, 6))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .rejected)
    }

    /// Without the permission the recording is silent although a video plays, and nobody has noticed yet.
    @Test func aRecordingThatWasNeverAudibleProvesNothing() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true), voiceprints: .user())
        try await ears.listen()
        #expect(ears.snapshot.echo == .cancelling)
        ears.audio.hear(silence(1) + tone(.stranger, 4) + silence(1.5))
        try await until { ears.snapshot.lastSpeech?.voice == .rejected }
        #expect(ears.utterances.isEmpty)
        try await until { ears.events.last == .speechDiscarded }
        ears.audio.hear(tone(.user, 4) + silence(1.5))
        try await until { ears.finals.count == 1 }

        // Now the sound of the Mac is in the recording, so it can be told from a person.
        ears.audio.hear(silence(1), played: tone(.unclear, 1))
        ears.audio.hear(tone(.stranger, 4) + silence(1.5))
        try await until { ears.finals.count == 2 }
        #expect(ears.finals[1].voice == .rejected)
    }

    /// The first moment of a video comes before its recording.
    @Test func aVideoThatBeginsDuringSpeechIsNotTakenForAPerson() async throws {
        let ears = Ears(.always, voiceprints: .user())
        ears.audio.forbidTap()
        try await ears.listen()
        ears.audio.hear(tone(.stranger, 0.6))
        try await until { ears.events.contains(.speechStarted) }
        ears.audio.play(true)
        ears.audio.hear(tone(.stranger, 4) + silence(1.5))
        try await until { ears.snapshot.lastSpeech?.voice == .rejected }
        try await until { ears.events.last == .speechDiscarded }
        #expect(ears.finals.isEmpty)
    }

    /// Its last words are handled when the Mac is silent again.
    @Test func theEndOfAVideoIsNotTakenForAPerson() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true), voiceprints: .user())
        ears.audio.forbidTap()
        try await ears.listen()
        ears.audio.hear(silence(1) + tone(.stranger, 4))
        try await ears.processed(5)
        ears.audio.play(false)
        ears.audio.hear(silence(1.5))
        try await until { ears.snapshot.lastSpeech?.voice == .rejected }
        #expect(ears.events == [.ready])
    }

    /// Without any access to system audio.
    @Test func hearsThroughItsOwnVoice() async throws {
        let audio = FakeAudioSystem()
        audio.forbidTap()
        let ears = Ears(.always, audio: audio, voiceprints: .user())
        try await ears.listen()
        audio.hear(silence(1))
        try await ears.processed(1)
        audio.play(true)
        let own = tone(.stranger, 6)
        await ears.hearing.played(OwnSound(samples: own, sampleRate: 16_000, time: audio.now))
        audio.hear(Array(own[..<48_000]))
        try await ears.processed(3.9)
        #expect(ears.events == [.ready], "its own voice is nobody")
        // Someone else speaks over it, so voice ID does not help.
        audio.hear(zip(own[48_000...], tone(.unclear, 1) + silence(2)).map { $0 + $1 })
        audio.hear(silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.events[1] == .speechStarted)
    }

    /// It falls silent when somebody speaks, and its speaker stays open meanwhile.
    @Test(arguments: [true, false]) func aLongSentenceOutlastsItsOwnVoice(isEnrolled: Bool) async throws {
        let audio = FakeAudioSystem()
        audio.forbidTap()
        let ears = Ears(.always, audio: audio, voiceprints: isEnrolled ? .user() : FakeVoiceprintStore())
        try await ears.listen()
        audio.play(true)
        let own = tone(.stranger, 2)
        await ears.hearing.played(OwnSound(samples: own, sampleRate: 16_000, time: audio.now))
        audio.hear(zip(own, silence(1.5) + tone(.unclear, 0.5)).map { $0 + $1 })
        audio.hear(tone(.unclear, 5) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(!ears.events.contains(.speechDiscarded))
        // The next sentence too.
        audio.hear(tone(.unclear, 1) + silence(1.5))
        try await until { ears.finals.count == 2 }
    }

    /// Its own voice says nothing about a video that plays as well.
    @Test func itsOwnVoiceVouchesForNoVideo() async throws {
        let audio = FakeAudioSystem()
        audio.forbidTap()
        let ears = Ears(.always, audio: audio, voiceprints: .user())
        try await ears.listen()
        audio.change {
            $0.output = AudioOutput(isHeadphones: false, isRunning: true)
            $0.processes = [AudioProcess(bundleID: "app.video", usesMicrophone: false, playsSound: true)]
        }
        await ears.hearing.played(OwnSound(samples: tone(.user, 5), sampleRate: 16_000, time: audio.now))
        audio.hear(zip(tone(.user, 5), tone(.stranger, 4) + silence(1)).map { $0 + $1 })
        audio.hear(silence(2))
        try await until { ears.snapshot.lastSpeech != nil }
        #expect(ears.finals.isEmpty)
    }

    /// The Mac may be so busy that seconds of sound wait to be heard. The video that began before them must not wait
    /// longer than they do.
    @Test func aVideoIsKnownBeforeTheSoundThatFollowsIt() async throws {
        let audio = FakeAudioSystem()
        audio.forbidTap()
        let ears = Ears(.always, audio: audio, voiceprints: .user())
        try await ears.listen()
        await ears.hearing.played(OwnSound(samples: tone(.user, 5), sampleRate: 16_000, time: audio.now))
        let sound = zip(tone(.user, 5), tone(.stranger, 4) + silence(1)).map { $0 + $1 } + silence(2)
        let (inbox, began) = (await ears.hearing.inbox, audio.now)
        let microphone = try #require(await ears.hearing.microphone?.id)
        audio.change {
            $0.output = AudioOutput(isHeadphones: false, isRunning: true)
            $0.processes = [AudioProcess(bundleID: "app.video", usesMicrophone: false, playsSound: true)]
        }
        // Without the way through a capture, so nothing gives the video a head start.
        for start in stride(from: 0, to: sound.count, by: 512) {
            inbox.yield(
                .audio(
                    microphone,
                    CapturedAudio(
                        microphone: Array(sound[start..<min(start + 512, sound.count)]), reference: nil,
                        sampleRate: 16_000, time: began + .seconds(Double(start) / 16_000))))
        }
        try await until { ears.snapshot.lastSpeech != nil }
        #expect(ears.finals.isEmpty)
    }

    /// The recording has not begun yet, and Gallium's own sound must not pass for it.
    @Test func aVideoThatJoinsItsOwnVoiceIsNoPerson() async throws {
        let audio = FakeAudioSystem()
        audio.forbidTap()
        let ears = Ears(.always, audio: audio, voiceprints: .user())
        try await ears.listen()
        audio.play(true)
        await ears.hearing.played(OwnSound(samples: tone(.user, 8), sampleRate: 16_000, time: audio.now))
        audio.hear(zip(Array(tone(.user, 8)[..<16_000]), tone(.stranger, 1)).map { $0 + $1 })
        try await until { ears.events.contains(.speechStarted) }
        audio.change { $0.processes = [AudioProcess(bundleID: "app.video", usesMicrophone: false, playsSound: true)] }
        audio.hear(zip(Array(tone(.user, 8)[16_000...]), tone(.stranger, 4) + silence(3)).map { $0 + $1 })
        try await until { ears.events.last == .speechDiscarded }
        #expect(ears.finals.isEmpty)
    }

    @Test func itsOwnSoundIsNotKept() {
        var own = OwnReference()
        let start = ContinuousClock.now
        for second in 0..<60 {
            own.add(OwnSound(samples: tone(.user, 1), sampleRate: 16_000, time: start + .seconds(second)))
        }
        #expect(own.count <= 7 * 16_000)
        let last = own.read(1_600, at: start + .seconds(59), sampleRate: 16_000)
        #expect(zip(last, tone(.user, 0.1)).allSatisfy { abs($0 - $1) < 0.01 })
    }

    /// macOS delivers only silence when the permission is missing.
    @Test func noticesThatItCanNotHearItsOwnVoice() async throws {
        let ears = Ears(.always, audio: FakeAudioSystem(playing: true))
        try await ears.listen()
        ears.audio.hear(silence(5), played: silence(5))
        #expect(ears.snapshot.echo == .cancelling)
        await ears.hearing.ownVoice(isAudible: true)
        ears.audio.hear(silence(3), played: silence(3))
        try await until { ears.snapshot.echo == .noSystemAudio }
        ears.audio.hear(silence(1), played: tone(.stranger, 1))
        try await until { ears.snapshot.echo == .cancelling }
    }
}

@Suite struct DailyUseTests {
    private let call = [AudioProcess(bundleID: "app.phone", usesMicrophone: true, playsSound: true)]
    private let dictation = [AudioProcess(bundleID: "app.dictation", usesMicrophone: true, playsSound: false)]

    @Test func pausesDuringACallAndResumes() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.change { $0.processes = call }
        ears.audio.change(after: 4)
        try await until { ears.snapshot.pause == .call }
        #expect(ears.audio.open.isEmpty)
        ears.audio.change { $0.processes = [] }
        ears.audio.change(after: 3)
        try await until { ears.audio.open.count == 1 }
        #expect(ears.snapshot.pause == nil)
    }

    @Test func theUserCanListenAnyway() async throws {
        let ears = Ears(.always)
        ears.audio.change { $0.processes = call }
        await ears.start()
        try await until { ears.snapshot.pause == .call }
        #expect(ears.audio.captures.isEmpty)
        // This is what the session does on a pause: it stops, and starts again when the pause is over.
        await ears.hearing.stop()
        #expect(ears.snapshot.pause == .call)
        await ears.hearing.listenDuringCall()
        #expect(ears.snapshot.pause == nil && ears.snapshot.isInCall)
        ears.audio.change(after: 1)
        try await ears.listen()

        // The next call pauses again.
        ears.audio.change { $0.processes = [] }
        ears.audio.change(after: 3)
        try await until { !ears.snapshot.isInCall }
        ears.audio.change { $0.processes = call }
        ears.audio.change(after: 4)
        try await until { ears.snapshot.pause == .call && ears.audio.open.isEmpty }
    }

    /// Hung up and called by someone else within the time that ends a call.
    @Test func listeningAnywayCountsForOneCallOnly() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.change { $0.processes = call }
        ears.audio.change(after: 4)
        try await until { ears.snapshot.pause == .call }
        await ears.hearing.listenDuringCall()
        #expect(ears.snapshot.pause == nil)
        ears.audio.change { $0.processes = [] }
        ears.audio.change(after: 1) {
            $0.processes = [AudioProcess(bundleID: "com.example.other", usesMicrophone: true, playsSound: true)]
        }
        ears.audio.change(after: 4)
        try await until { ears.snapshot.pause == .call && ears.audio.open.isEmpty }
    }

    @Test func micOffWinsOverResuming() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.change { $0.processes = call }
        ears.audio.change(after: 4)
        try await until { ears.snapshot.pause == .call }
        await ears.hearing.stop()
        #expect(ears.snapshot.pause == .call)
        ears.audio.change { $0.processes = [] }
        ears.audio.change(after: 3)
        try await until { ears.snapshot.pause == nil }
        ears.audio.change(after: 3)
        try await Task.sleep(for: .milliseconds(30))
        #expect(ears.audio.open.isEmpty)
        #expect(ears.audio.captures.count == 1)
    }

    /// It was open before Gallium looked, so it says nothing about a dictation.
    @Test func worksBesideAnAppThatAlwaysHasTheMicrophoneOpen() async throws {
        let ears = Ears(.always)
        ears.audio.change { $0.processes = dictation }
        try await ears.listen()
        ears.audio.change(after: 2)
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.snapshot.pause == nil)
    }

    @Test func followsTheMicrophone() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.hear(tone(.user, 1.5))
        try await until { ears.events.contains(.speechStarted) }
        ears.audio.change { $0.microphone = headset }
        try await until { ears.audio.captures.count == 2 && ears.audio.open.count == 1 }
        #expect(ears.snapshot.microphone == headset)
        // What was already said is not lost.
        try await until { ears.finals.count == 1 }

        ears.audio.change { $0.microphone = nil }
        try await until { ears.snapshot.pause == .noMicrophone }
        #expect(ears.audio.open.isEmpty)
        ears.audio.change { $0.microphone = builtIn }
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 2 }
        #expect(!ears.isEnded)
    }

    /// Lets time pass again and again: hearing may notice what happened only after the first time.
    private func pass(_ seconds: Double, in ears: Ears, until condition: @Sendable () -> Bool) async throws {
        try await until {
            if condition() { return true }
            ears.audio.change(after: seconds)
            try? await Task.sleep(for: .milliseconds(100))
            return condition()
        }
    }

    @Test func survivesSleepAndABrokenDevice() async throws {
        let ears = Ears(.always)
        try await ears.listen()
        ears.audio.change { $0.isAsleep = true }
        try await until { ears.snapshot.pause == .asleep && ears.audio.open.isEmpty }
        ears.audio.change(after: 3_600) { $0.isAsleep = false }
        try await until { ears.audio.open.count == 1 }

        ears.audio.open.first?.breakOff()
        try await pass(1, in: ears) { ears.audio.captures.count >= 3 }

        // Open, but nothing arrives any more.
        let count = ears.audio.captures.count
        try await pass(10, in: ears) { ears.audio.captures.count > count }
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
    }
}
