import Foundation
import Hearing
import Testing

@testable import HearingLive

@Suite struct SegmenterTests {
    private let block = SpeechBlock.size

    @Test func shortPausesDoNotEndSpeech() {
        var segmenter = SpeechSegmenter(rules: HearingRules())
        #expect(segmenter.add(0.4, samples: block) == nil)
        #expect(segmenter.add(0.5, samples: block) == .began)
        #expect(segmenter.add(0.1, samples: block) == nil)
        #expect(segmenter.add(0.1, samples: block) == nil)
        #expect(segmenter.add(0.9, samples: block) == nil)
        #expect(segmenter.add(0.1, samples: block) == nil)
        #expect(segmenter.add(0.4, samples: block) == nil)
        #expect(segmenter.add(0.1, samples: block) == nil)
        #expect(segmenter.add(0.1, samples: block) == .ended)
        #expect(!segmenter.isSpeech)
    }
}

@Suite struct CallDetectorTests {
    private let start = ContinuousClock.now

    private func situation(_ seconds: Double, _ processes: [AudioProcess]) -> AudioSituation {
        AudioSituation(time: start + .seconds(seconds), processes: processes)
    }

    private func app(_ id: String, records: Bool, plays: Bool) -> AudioProcess {
        AudioProcess(bundleID: id, usesMicrophone: records, playsSound: plays)
    }

    @Test func onlyRecordingAndPlayingTogetherIsACall() {
        var calls = CallDetector(rules: HearingRules())
        let dictation = app("app.dictation", records: true, plays: false)
        let video = app("app.video", records: false, plays: true)
        for second in 0...20 { calls.update(situation(Double(second), [dictation, video])) }
        #expect(!calls.isInCall)

        let phone = app("app.phone", records: true, plays: true)
        calls.update(situation(21, [dictation, phone]))
        #expect(!calls.isInCall)
        calls.update(situation(24, [dictation, phone]))
        #expect(calls.isInCall)
        calls.update(situation(25, [dictation]))
        #expect(calls.isInCall)
        calls.update(situation(27, [dictation]))
        #expect(!calls.isInCall)
    }

    @Test func aDictationAppThatBeepsIsNoCall() {
        var calls = CallDetector(rules: HearingRules())
        calls.update(situation(0, []))
        for second in stride(from: 1.0, to: 30, by: 2) {
            calls.update(situation(second, [app("app.dictation", records: true, plays: true)]))
            calls.update(situation(second + 1, [app("app.dictation", records: true, plays: false)]))
            #expect(!calls.isInCall)
        }
    }

    @Test func helpersOfABrowserCountTogether() {
        var calls = CallDetector(rules: HearingRules())
        calls.update(
            situation(
                0,
                [
                    app("com.browser.helper.audio", records: true, plays: false),
                    app("com.browser.Helper", records: false, plays: true),
                ]))
        // It was running before Gallium began to listen, so there is no waiting.
        #expect(calls.isInCall)
    }

    @Test func namedAppsAndProcessesWithoutANameAreNoCalls() {
        var calls = CallDetector(rules: HearingRules(), ignored: ["app.studio"])
        calls.update(
            situation(0, [app("app.studio", records: true, plays: true), app("", records: true, plays: true)]))
        #expect(!calls.isInCall)
    }
}

@Suite struct EchoTests {
    /// Every sample comes out once and in its place, whatever starts and stops.
    @Test func keepsEverySampleInOrder() async {
        let stage = EchoStage(rules: HearingRules(), canceller: FakeCanceller())
        let voice = (0..<64_000).map { Float($0) / 100_000 }
        var out: [Float] = []
        for start in stride(from: 0, to: voice.count, by: 500) {
            let range = start..<min(start + 500, voice.count)
            // No reference, then a silent one, a loud one, a silent one, and none again.
            let played: [Float]? =
                switch start {
                case ..<10_000, 60_000...: nil
                case 20_000..<30_000: [Float](repeating: 0.01, count: range.count)
                default: [Float](repeating: 0, count: range.count)
                }
            let echo = played ?? [Float](repeating: 0, count: range.count)
            out += await stage.process(zip(voice[range], echo).map(+), played: played).audio
        }
        #expect(out.count == voice.count)
        let worst = zip(out, voice).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 0.0001)
    }

    /// The fake canceller fails unless the reference comes 40 ms ahead, even if both were recorded at the same time.
    @Test func referenceComesAheadOfTheMicrophone() async throws {
        let toolkit = HearingToolkit(
            detector: FakeDetector(), recognizer: FakeRecognizer(calls: ModelCalls()), canceller: FakeCanceller())
        let chain = ListeningChain(rules: HearingRules(), toolkit: toolkit)
        let music = tone(.stranger, 4, rate: 48_000)
        let blocks = try await chain.take(
            CapturedAudio(microphone: music, reference: music, sampleRate: 48_000, time: .now))
        #expect(blocks.count >= 14)
        #expect(blocks.allSatisfy { $0.speechProbability == 0 && $0.audio.allSatisfy { $0 == 0 } })
    }

    /// The tap opens after the sound has begun, so its first moment proves nothing about where a sound comes from.
    @Test func onlyBlocksWithAReferenceFromStartToEndCount() async throws {
        let toolkit = HearingToolkit(
            detector: FakeDetector(), recognizer: FakeRecognizer(calls: ModelCalls()), canceller: FakeCanceller())
        let chain = ListeningChain(rules: HearingRules(), toolkit: toolkit)
        let start = ContinuousClock.now
        var blocks: [HeardBlock] = []
        for piece in 0..<40 {
            blocks += try await chain.take(
                CapturedAudio(
                    microphone: silence(0.1), reference: (10..<30).contains(piece) ? silence(0.1) : nil,
                    sampleRate: 16_000, time: start + .milliseconds(100 * piece)))
        }
        // From 1.0 to 3.0 s it was recorded; the first 0.3 s of that do not count.
        for block in blocks where block.hasReference {
            #expect(block.end - SpeechBlock.size >= 20_800 && block.end <= 48_000)
        }
        // The five whole blocks between 24 576 and 45 056.
        #expect(blocks.count { $0.hasReference } == 5)
    }

    @Test func theGateOnlyMutesWhatWasCancelled() async throws {
        let toolkit = HearingToolkit(
            detector: FakeDetector(), recognizer: FakeRecognizer(calls: ModelCalls()), canceller: FakeCanceller())
        let chain = ListeningChain(rules: HearingRules(), toolkit: toolkit)
        let whisper = tone(.user, 1, level: 0.002)
        let blocks = try await chain.take(
            CapturedAudio(microphone: whisper, reference: nil, sampleRate: 16_000, time: .now))
        #expect(blocks.allSatisfy { $0.audio.contains { $0 != 0 } })
    }
}

@Suite struct LoopbackTimingTests {
    @Test(arguments: [-800, 0, 480, 5_000])
    func findsTheDelay(delay: Int) {
        var random = SystemRandomNumberGenerator()
        let noise = (0..<40_000).map { _ in Float.random(in: -0.3...0.3, using: &random) }
        let played = Array(noise[8_000..<32_000])
        let heard = noise[(8_000 - delay)..<(32_000 - delay)].map { $0 * 0.2 }
        let found = LoopbackTiming.delay(of: heard, after: played)
        #expect(found.samples == delay)
        #expect(found.clarity > 0.9)
    }
}

@Suite struct ListeningChainTests {
    private let toolkit = HearingToolkit(
        detector: FakeDetector(), recognizer: FakeRecognizer(calls: ModelCalls()), canceller: FakeCanceller())

    @Test func dropsWhatTwoMicrophonesBothRecorded() async throws {
        let chain = ListeningChain(rules: HearingRules(), toolkit: toolkit)
        let start = ContinuousClock.now
        let audio = tone(.user, 4)
        _ = try await chain.take(
            CapturedAudio(microphone: Array(audio[..<32_000]), reference: nil, sampleRate: 16_000, time: start))
        // The second one began half a second before the first one was closed.
        _ = try await chain.take(
            CapturedAudio(
                microphone: Array(audio[24_000...]), reference: silence(2.5), sampleRate: 16_000,
                time: start + .seconds(1.5)))
        #expect(await chain.position == 64_000)
    }

    @Test func blocksKnowWhenTheyWereSpoken() async throws {
        let chain = ListeningChain(rules: HearingRules(), toolkit: toolkit)
        let start = ContinuousClock.now
        var blocks: [HeardBlock] = []
        for piece in 0..<100 {
            blocks += try await chain.take(
                CapturedAudio(
                    microphone: silence(0.01, rate: 48_000), reference: nil, sampleRate: 48_000,
                    time: start + .milliseconds(10 * piece)))
        }
        #expect(blocks.count == 3)
        let ends = blocks.map { start.duration(to: $0.ended) / .seconds(1) }
        for (end, expected) in zip(ends, [0.256, 0.512, 0.768]) { #expect(abs(end - expected) < 0.005) }
    }
}

@Suite struct LanguageTests {
    @Test(arguments: [
        ("Open the calendar and show me the next week", "en"),
        ("Öffne den Kalender und zeig mir die nächste Woche", "de"),
        ("Ouvre le calendrier et montre-moi la semaine prochaine", "fr"),
    ])
    func tellsTheLanguage(text: String, language: String) {
        #expect(SpokenLanguage.of(text, preferred: ["de", "en"])?.languageCode?.identifier == language)
    }
}

@Suite struct CoreAudioTests {
    /// Reads devices and apps of this Mac. That opens nothing and needs no permission.
    @Test func theRealSituationCanBeRead() async {
        var situations = CoreAudioSystem().situations().makeAsyncIterator()
        let first = await situations.next()
        let second = await situations.next()
        #expect(first != nil && second != nil)
        #expect(first?.isAsleep == false)
    }
}
