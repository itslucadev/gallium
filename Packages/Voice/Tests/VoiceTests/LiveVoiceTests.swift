import Core
import Foundation
import Testing
import Voice

@testable import VoiceLive

/// The whole way from text to sound, with a scripted server and an engine that renders to memory.
struct LiveVoiceTests {
    private static let service = "ElevenLabs"

    // MARK: Speaking

    @Test func speaksWithoutGapsWhileTheTextIsStillArriving() async throws {
        // Odd, so that sentences do not end where the blocks of the engine do. Long, so that a busy Mac keeps up.
        let server = try await ScriptedServer { _ in .init(millisecondsPerCharacter: 61) }
        let bench = Bench(server: server.base)
        let (text, writer) = AsyncStream<String>.makeStream()
        var events = bench.voice.speak(text, language: nil).makeAsyncIterator()
        writer.yield("The first sentence is here. The sec")
        #expect(try await events.next() == .started)
        // It speaks, and the answer is not complete yet.
        writer.yield("ond one follows. And the third one ends it.")
        #expect(try await events.next() == .spoke("The first sentence is here."))
        writer.finish()
        #expect(try await events.next() == .spoke("The second one follows."))
        #expect(try await events.next() == .spoke("And the third one ends it."))
        #expect(try await events.next() == nil)

        let sent = server.texts.flatMap { $0 }
        #expect(sent == ["The first sentence is here. ", "The second one follows. ", "And the third one ends it. "])
        #expect(server.keys == ["test-key"])
        let sound = Loudness(bench.output.recording)
        #expect(sound.gaps == [])
        #expect(abs(sound.length - Double(sent.joined().count * 61)) < 5)
        #expect(bench.problems.isEmpty && bench.systemTexts.isEmpty)
    }

    @Test func theReferenceIsWhatWasPlayed() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        let audio = bench.voice.playedAudio()
        _ = try await bench.say("One short sentence. And another one.")
        var samples: [Float] = []
        var end: UInt64 = 0
        let expected = server.texts.joined().joined().count * 240
        for await piece in audio {
            #expect(piece.sampleRate == 24_000)
            #expect(piece.hostTime > end)
            end = piece.hostTime
            samples += piece.samples
            if samples.count >= expected { break }
        }
        #expect(samples.count == expected)
        let played = Loudness(bench.output.recording).sound
        #expect(abs(Loudness(samples, sampleRate: 24_000).sound - played) < 5)
    }

    @Test func aKeyThatCannotBeReadIsNamedOnceAndTheSystemVoiceSpeaks() async throws {
        let bench = Bench(server: nowhere)
        bench.lockKey()
        #expect(try await bench.say("Still heard.") == [.started, .spoke("Still heard.")])
        _ = try await bench.say("Again.")
        #expect(bench.problems == [.unexpected(detail: "key not readable")])
        #expect(bench.systemTexts.count == 2)
        await #expect(throws: Problem.unexpected(detail: "key not readable")) {
            try await bench.voice.voices(from: .elevenLabs)
        }
    }

    @Test func sayingNothingIsFine() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        #expect(try await bench.say("🎉").isEmpty)
        #expect(bench.problems.isEmpty)
    }

    // MARK: Stopping

    @Test func stopsAtOnceInTheMiddleOfASentence() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        let (text, writer) = AsyncStream<String>.makeStream()
        var events = bench.voice.speak(text, language: nil).makeAsyncIterator()
        writer.yield("Short one. This sentence is long enough to be interrupted in the middle of it. ")
        #expect(try await events.next() == .started)
        #expect(try await events.next() == .spoke("Short one."))
        try await Task.sleep(for: .milliseconds(100))
        let before = bench.output.recording.count
        await bench.voice.stop()
        writer.yield("Never heard. ")
        #expect(try await events.next() == nil)
        await expectSilence(after: before, in: bench.output)
    }

    /// Counts samples instead of time, because a busy Mac renders late.
    private func expectSilence(after stop: Int, in output: OfflineOutput) async {
        // One block of 10 ms may be on its way, plus 5 ms of fading out.
        let start = stop + 480 * 3
        #expect(await eventually { output.recording.count > start + 9_600 })
        #expect(output.recording.dropFirst(start).allSatisfy { abs($0) < 0.001 })
    }

    @Test func stopsWhileConnectingAndBetweenSentences() async throws {
        let server = try await ScriptedServer { _ in .init(fault: (0, .silence)) }
        let bench = Bench(server: server.base)
        let (text, writer) = AsyncStream<String>.makeStream()
        let events = bench.voice.speak(text, language: nil)
        writer.yield("Nobody hears this. ")
        let start = ContinuousClock.now
        await bench.voice.stop()
        // Without waiting for the silent server, which would take three seconds. A busy Mac needs a while too.
        #expect(ContinuousClock.now - start < .milliseconds(2_700))
        for try await event in events { Issue.record("\(event)") }

        let quick = try await ScriptedServer()
        let second = Bench(server: quick.base)
        let (more, moreWriter) = AsyncStream<String>.makeStream()
        var spoken = second.voice.speak(more, language: nil).makeAsyncIterator()
        moreWriter.yield("Yes. \n")
        #expect(try await spoken.next() == .started)
        #expect(try await spoken.next() == .spoke("Yes."))
        await second.voice.stop()
        #expect(try await spoken.next() == nil)
        #expect(bench.problems.isEmpty && second.problems.isEmpty)
        #expect(bench.systemTexts.isEmpty && second.systemTexts.isEmpty)
        #expect(bench.output.recording.allSatisfy { $0 == 0 })
    }

    @Test func aNewAnswerReplacesTheOldOne() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        let (text, writer) = AsyncStream<String>.makeStream()
        var old = bench.voice.speak(text, language: nil).makeAsyncIterator()
        writer.yield("This is the old answer, and it would go on for quite a while. ")
        #expect(try await old.next() == .started)
        #expect(try await bench.say("New.") == [.started, .spoke("New.")])
        #expect(try await old.next() == nil)
    }

    @Test func endsWhenNobodyListens() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        let (text, writer) = AsyncStream<String>.makeStream()
        writer.yield("This is a sentence that nobody wants to hear to its end. ")
        let events = bench.voice.speak(text, language: nil)
        let listening = Task { for try await _ in events {} }
        #expect(await eventually { !Loudness(bench.output.recording).length.isZero })
        listening.cancel()
        _ = await listening.result
        await expectSilence(after: bench.output.recording.count, in: bench.output)
    }

    // MARK: Falling back

    /// Every way to fail in the middle of the second sentence, "The number is twelve hundred and five."
    @Test(arguments: [
        (ScriptedServer.Fault.drop, Problem.unavailable(service: service)),
        (.error("quota_exceeded"), .usageLimit(service: service)),
        (.error("invalid_api_key"), .invalidKey(service: service)),
        (.silence, .unavailable(service: service)),
    ])
    func theSystemVoiceGoesOnAtTheSameWord(fault: ScriptedServer.Fault, problem: Problem) async throws {
        // 13 characters for the first sentence with its space, then "The number is tw".
        let isSilent = if case .silence = fault { true } else { false }
        // The fault has to be noticed long before "tw" is heard, or the word is rightly said again in full.
        let pace = 120
        let server = try await ScriptedServer { _ in .init(fault: (13 + 16, fault), millisecondsPerCharacter: pace) }
        // Long enough that a busy machine does not look like a silent server.
        let bench = Bench(server: server.base, limits: .init(silence: .seconds(isSilent ? 1 : 3)))
        let events = try await bench.say("All is well. The number is twelve hundred and five. That is all.")
        #expect(
            events == [
                .started, .spoke("All is well."), .spoke("The number is twelve hundred and five."),
                .spoke("That is all."),
            ])
        #expect(bench.systemTexts == ["twelve hundred and five.", "That is all."])
        #expect(bench.problems == [problem])
        // Every character once: "tw" was taken back.
        let expected = (13 + 14) * pace + bench.systemTexts.joined().count * 10
        let extra = Loudness(bench.output.recording).sound - Double(expected)
        #expect(abs(extra) < 15, "\(extra) ms too much")
    }

    @Test func aSentenceThatOnlyMissesItsEndMarkIsNotRepeated() async throws {
        let server = try await ScriptedServer { _ in .init(fault: (12, .drop)) }
        let bench = Bench(server: server.base)
        #expect(
            try await bench.say("All is well. That is all.") == [
                .started, .spoke("All is well."), .spoke("That is all."),
            ])
        #expect(bench.systemTexts == ["That is all."])
    }

    @Test func repeatsTheSentenceIfItCannotKnowTheWord() async throws {
        let server = try await ScriptedServer { _ in .init(fault: (5, .drop), hasAlignment: false) }
        let bench = Bench(server: server.base)
        #expect(try await bench.say("One two three.") == [.started, .spoke("One two three.")])
        #expect(bench.systemTexts == ["One two three."])
    }

    @Test func aRejectedKeyIsReportedOnceAndNotTriedAgain() async throws {
        let server = try await ScriptedServer { number in
            number == 0 ? .init(fault: (0, .error("invalid_api_key"))) : .init()
        }
        let bench = Bench(server: server.base)
        #expect(try await bench.say("First answer.") == [.started, .spoke("First answer.")])
        #expect(try await bench.say("Second answer.") == [.started, .spoke("Second answer.")])
        #expect(bench.systemTexts == ["First answer.", "Second answer."])
        #expect(bench.problems == [.invalidKey(service: Self.service)])
        #expect(server.keys.count == 1)

        bench.use(key: "new-key")
        #expect(try await bench.say("Third answer.") == [.started, .spoke("Third answer.")])
        #expect(server.keys == ["test-key", "new-key"])
        #expect(bench.systemTexts.count == 2)
    }

    @Test func aProblemThatStaysIsReportedOnceUntilItWorksAgain() async throws {
        let server = try await ScriptedServer { number in
            number == 2 ? .init() : .init(fault: (0, .error("quota_exceeded")))
        }
        let bench = Bench(server: server.base, pauses: (.zero, .zero))
        for _ in 0..<2 { _ = try await bench.say("Again.") }
        #expect(server.keys.count == 2)
        #expect(bench.problems == [.usageLimit(service: Self.service)])
        for _ in 0..<2 { _ = try await bench.say("Again.") }
        #expect(bench.systemTexts.count == 3)
        #expect(bench.problems.count == 2)
    }

    @Test func speaksWithoutKeyOrNetwork() async throws {
        let keyless = Bench(server: nowhere, key: nil)
        #expect(try await keyless.say("No key.") == [.started, .spoke("No key.")])
        #expect(keyless.problems.isEmpty)

        let offline = Bench(server: nowhere)
        #expect(try await offline.say("No network. Still here.").count == 3)
        #expect(offline.systemTexts == ["No network.", "Still here."])
        #expect(offline.problems.count == 1)
    }

    @Test func aConnectionLostBetweenSentencesIsReplaced() async throws {
        let server = try await ScriptedServer { number in .init(dropsAfterSentences: number == 0 ? 1 : nil) }
        let bench = Bench(server: server.base)
        let (text, writer) = AsyncStream<String>.makeStream()
        var events = bench.voice.speak(text, language: nil).makeAsyncIterator()
        writer.yield("Let me look.\n")
        #expect(try await events.next() == .started)
        #expect(try await events.next() == .spoke("Let me look."))
        writer.yield("Found it.")
        writer.finish()
        #expect(try await events.next() == .spoke("Found it."))
        #expect(try await events.next() == nil)
        #expect(server.texts == [["Let me look. "], ["Found it. "]])
        #expect(bench.problems.isEmpty && bench.systemTexts.isEmpty)
    }

    @Test func aSentenceSentIntoALostConnectionIsSentAgain() async throws {
        let server = try await ScriptedServer { number in .init(dropsAfterSentences: number == 0 ? 1 : nil) }
        let bench = Bench(server: server.base)
        #expect(
            try await bench.say("Let me look. Found it.") == [
                .started, .spoke("Let me look."), .spoke("Found it."),
            ])
        #expect(server.texts == [["Let me look. "], ["Found it. "]])
        #expect(bench.problems.isEmpty && bench.systemTexts.isEmpty)
    }

    @Test func aBrokenOutputIsAProblem() async throws {
        let bench = Bench(server: nowhere, key: nil, output: BrokenOutput())
        await #expect(throws: Problem.self) { try await bench.say("Hello.") }
    }

    // MARK: The real system voice, rendered to memory

    @Test(arguments: [("Guten Tag. Wie geht es dir?", "de"), ("Good morning. How are you?", "en")])
    func theSystemVoiceSpeaks(text: String, language: String) async throws {
        let bench = Bench(server: nowhere, choice: .system(id: nil), usesRealSystemVoice: true)
        let events = try await bench.say(text, language: Locale.Language(identifier: language))
        #expect(events.count == 3)
        let sound = Loudness(bench.output.recording)
        #expect(sound.length > 1_000 && sound.length < 5_000)
        #expect(bench.problems.isEmpty)
        #expect(
            SystemSpeech.voice(nil, for: Locale.Language(identifier: language))?.language.hasPrefix(language) == true)
    }
}

/// The connection for an answer is opened while the main model still thinks.
@Suite struct StandbyTests {
    @Test func theNextAnswerTakesTheOpenConnection() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        await bench.voice.prepare(language: nil)
        await bench.voice.prepare(language: nil)
        #expect(await eventually { server.keys.count == 1 })
        _ = try await bench.say("One.")
        _ = try await bench.say("Two.")
        #expect(server.texts.map { $0.joined() } == ["One. ", "Two. "])
        #expect(bench.problems.isEmpty)
    }

    @Test func anotherLanguageOrKeyNeedsAnotherConnection() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        await bench.voice.prepare(language: Locale.Language(identifier: "en"))
        #expect(await eventually { server.keys.count == 1 })
        _ = try await bench.say("Eins.", language: Locale.Language(identifier: "de"))
        bench.use(key: "new-key")
        _ = try await bench.say("Zwei.", language: Locale.Language(identifier: "en"))
        #expect(server.keys == ["test-key", "test-key", "new-key"])
        #expect(server.texts.first?.isEmpty == true)
    }

    @Test func aConnectionThatDiedMeanwhileCostsNoWord() async throws {
        let server = try await ScriptedServer { number in
            ScriptedServer.Script(fault: number == 0 ? (0, .drop) : nil)
        }
        let bench = Bench(server: server.base)
        await bench.voice.prepare(language: nil)
        #expect(await eventually { server.keys.count == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await bench.say("One.").contains(.spoke("One.")))
        #expect(bench.systemTexts.isEmpty)
        #expect(bench.problems.isEmpty)
    }

    @Test func nobodyKeepsItForever() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base, limits: .init(standby: .milliseconds(50)))
        await bench.voice.prepare(language: nil)
        #expect(await eventually { server.keys.count == 1 })
        try await Task.sleep(for: .milliseconds(150))
        _ = try await bench.say("One.")
        #expect(server.keys.count == 2)
    }

    @Test func withoutAKeyNothingIsOpened() async throws {
        let server = try await ScriptedServer()
        await Bench(server: server.base, key: nil).voice.prepare(language: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(server.keys.isEmpty)
    }
}
