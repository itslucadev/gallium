import Core
import Decider
import Hearing
import Models
import Session
import Testing
import UI

/// The way from a voice through the whole composition to the pilot. What the pilot does with it is tested there.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TrustTests {
    private func bench(_ calls: [ToolCall] = [sending]) async -> Bench {
        let bench = Bench(
            FakeInstalledAgent(calls: calls, answer: "Finished."), decision: Decision(.mainModel, source: .model))
        // The mode in which nothing else would ask.
        bench.composition.setup.update { $0.confirmation = .full }
        // Right after Gallium's own voice a yes would not count, whoever says it.
        bench.settings.update { $0.switches.voiceOff = true }
        await bench.start()
        await until("listening") { bench.hearing.isListening }
        return bench
    }

    @Test(arguments: [VoiceMatch.rejected, .tooShort])
    func aRequestOfAnUnknownVoiceArrivesUntrusted(voice: VoiceMatch) async {
        let bench = await bench([.openApp("Notes"), .openApp("Mail")])
        bench.say("Open Notes and Mail", voice)
        await until("done") { bench.snapshot.outcome == .done }
        #expect(bench.pilot.trusts == [.untrusted, .untrusted])
        #expect(bench.pilot.actions == [.openApp("Notes"), .openApp("Mail")])
    }

    @Test func aKnownVoiceAndTheTalkKeyAndTypingAreTrusted() async {
        let known = await bench([.openApp("Notes")])
        known.say("Open Notes", .confirmed)
        await until("known voice") { known.pilot.trusts == [.trusted] }

        let key = await bench([.openApp("Notes")])
        await key.send(.talk(true))
        key.say("Open Notes", .notChecked)
        await until("talk key") { key.pilot.trusts == [.trusted] }

        let typed = await bench([.openApp("Notes")])
        await typed.send(.submit("Open Notes"))
        await until("typed") { typed.pilot.trusts == [.trusted] }
    }

    @Test(arguments: [VoiceMatch.rejected, .tooShort])
    func onlyAConfirmedVoiceOrTheTalkKeySaysYes(voice: VoiceMatch) async {
        for isKey in [true, false] {
            let bench = await bench()
            bench.say("Send the draft", voice)
            await until("question") { bench.snapshot.confirmation != nil }
            try? await Task.sleep(for: .milliseconds(450))
            bench.say("yes", voice)
            await until("told why") { bench.snapshot.wasYesIgnored }
            #expect(bench.pilot.actions.isEmpty)
            if isKey { await bench.send(.talk(true)) }
            bench.say("yes", isKey ? .notChecked : .confirmed)
            await until("sent") { bench.pilot.actions == [sending] }
        }
    }

    @Test(arguments: ["no", "stop"]) func anyVoiceDeclines(words: String) async {
        let bench = await bench()
        bench.say("Send the draft", .confirmed)
        await until("question") { bench.snapshot.confirmation != nil }
        bench.say(words, .rejected)
        await until("declined") { bench.snapshot.confirmation == nil && bench.snapshot.outcome != nil }
        #expect(bench.pilot.actions.isEmpty)
    }

    @Test func onlyAConfirmedVoiceOrTheTalkKeyEndsAPause() async {
        let bench = Bench(BusyAgent(), decision: Decision(.mainModel, source: .model))
        await bench.start()
        await until("listening") { bench.hearing.isListening }
        await bench.send(.submit("Write a long letter"))
        await until("working") { bench.pilot.isRunning }
        bench.pilot.pause()
        await until("paused") { bench.snapshot.pauses == [.takeover] }
        try? await Task.sleep(for: .milliseconds(450))
        bench.say("go on", .rejected)
        bench.say("go on", .tooShort)
        bench.say("go on", .confirmed)
        await until("known voice") { bench.pilot.resumes == 1 }
        await bench.send(.talk(true))
        bench.say("go on", .notChecked)
        await until("talk key") { bench.pilot.resumes == 2 }
        await bench.composition.stop()
        #expect(bench.pilot.resumes == 2)
    }

    /// Yes to "Did you mean me?" is a click, and a click proves no voice.
    @Test func claimedSpeechStillAsksBeforeEveryRisk() async throws {
        let bench = Bench(
            FakeInstalledAgent(calls: [sending], answer: "Finished."), decision: Decision(.ignore, source: .model))
        bench.composition.setup.update { $0.confirmation = .full }
        bench.settings.update { $0.switches.voiceOff = true }
        await bench.start()
        await until("listening") { bench.hearing.isListening }
        bench.say("Gallium, send the draft", .confirmed)
        await until("card") { bench.snapshot.speechNotice != nil }
        await bench.send(.claimSpeech(try #require(bench.snapshot.speechNotice).id))
        await until("question") { bench.snapshot.confirmation != nil }
        #expect(bench.pilot.trusts == [.untrusted])
        #expect(bench.pilot.actions.isEmpty)
        await bench.composition.stop()
    }

    @Test func theStricterRequestCountsUntilATaskIsDone() async {
        for (first, second) in [(VoiceMatch.rejected, VoiceMatch.confirmed), (.confirmed, .rejected)] {
            let bench = await bench()
            bench.say("Send the draft", first)
            await until("question") { bench.snapshot.confirmation != nil }
            bench.say("Only to Anna please", second)
            await until("corrected") { bench.pilot.trusts.count == 2 && bench.snapshot.confirmation != nil }
            #expect(bench.pilot.trusts.last == .untrusted)
            bench.say("stop", .confirmed)
            await until("stopped") { bench.snapshot.outcome == .stopped }
            // The model still knows the stopped request and may finish it with this one.
            bench.say("Send the letter", .confirmed)
            await until("next request") { bench.pilot.trusts.count == 3 && bench.snapshot.confirmation != nil }
            #expect(bench.pilot.trusts.last == .untrusted)
            try? await Task.sleep(for: .milliseconds(450))
            bench.say("yes", .confirmed)
            await until("done") { bench.snapshot.outcome == .done }
            bench.say("Send the invitation", .confirmed)
            await until("new request") { bench.pilot.trusts.count == 4 }
            #expect(bench.pilot.trusts.last == .trusted)
            await bench.composition.stop()
        }
    }
}

/// Works until it is stopped.
private struct BusyAgent: InstalledAgent {
    func isReady() async -> Bool { true }
    func stop() async {}
    func run(_ turn: Turn, tools: any Toolbox) -> AsyncThrowingStream<AgentEvent, any Error> {
        AsyncThrowingStream { _ in }
    }
}
