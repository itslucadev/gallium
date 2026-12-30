import Accelerate
import Foundation
import Hearing
import Testing

@testable import HearingLive

/// Someone speaks while Gallium speaks on the speakers of the Mac, with the real models. Simulated: the echo went
/// through a small speaker and a room that exist only as numbers. Off unless GALLIUM_MODELS names the models.
@Suite(.serialized, .enabled(if: RealModels.folder != nil))
struct TalkingOverTests {
    enum Access: String, CaseIterable {
        /// The Mac is recorded, and Gallium's own voice is known.
        case recorded
        /// No access to system audio, only Gallium's own voice.
        case silent
        /// As before Gallium knew its own voice.
        case nothing
    }

    struct Case: CustomTestStringConvertible {
        let text: String
        let voice: String
        /// Seconds after the answer began.
        let at: Double
        /// Decibels of the echo above the voice of the user.
        let echo: Float
        let access: Access
        var testDescription: String { "\(access) \(Int(echo)) dB at \(at) s: \(text)" }
    }

    struct Outcome {
        /// Seconds after the first word.
        var noticed: Double?
        var firstText: Double?
        var texts: [String] = []
        var final: Utterance?
        var falseAlarms = 0
    }

    /// Loaded once for all cases, which follow each other.
    struct Loaded: HearingModelSource {
        let toolkit: HearingToolkit
        func load(_ parts: Set<ModelPart>, progress: @escaping @Sendable (Double) -> Void) async throws
            -> HearingToolkit
        {
            toolkit
        }
    }
    static let toolkit = Task { try await RealModels.toolkit() }
    static let prints = Task {
        var prints: [String: Voiceprint] = [:]
        for (voice, language) in [("Anna", "de"), ("Samantha", "en")] {
            var embeddings: [[Float]] = []
            for sentence in EnrollmentSentences.all(in: Locale.Language(identifier: language)) {
                embeddings.append(try await toolkit.value.embedder!.embedding(of: Speaker.say(sentence, voice)))
            }
            prints[voice] = Voiceprint(microphone: builtIn, embeddings: embeddings)
        }
        return prints
    }

    static let answer =
        "The window in front shows your calendar for this week. There are three meetings on Monday, and the first one "
        + "begins at nine in the morning. On Tuesday you have lunch with the design team, and Wednesday is still free."

    @Test func measure() async throws {
        let sentences = [
            ("Stopp!", "Anna"), ("Stop!", "Samantha"),
            ("Warte mal, das meine ich nicht. Öffne bitte den Kalender.", "Anna"),
            ("No, that is not what I mean. Please open the calendar.", "Samantha"),
        ]
        for access in Access.allCases
        where ProcessInfo.processInfo.environment["OVER"].map({ $0 == access.rawValue }) ?? true {
            for echo in ProcessInfo.processInfo.environment["ECHO"].flatMap(Float.init).map({ [$0] }) ?? [0, 12] {
                for at in [0.5, 3.0] {
                    for (text, voice) in sentences {
                        let one = Case(text: text, voice: voice, at: at, echo: echo, access: access)
                        let outcome = try await run(one)
                        func time(_ value: Double?) -> String { value.map { String(format: "%5.2f", $0) } ?? "    -" }
                        defer { fflush(stdout) }
                        print(
                            "MEASURE \(access) echo \(Int(echo)) dB, at \(at) s: noticed \(time(outcome.noticed)) text",
                            "\(time(outcome.firstText)) false \(outcome.falseAlarms) \(outcome.final?.voice.rawValue ?? "-")",
                            "| \(text) | \(outcome.texts.joined(separator: " / ").suffix(110)) | \(outcome.final?.text ?? "-")"
                        )
                    }
                }
            }
        }
    }

    /// What is left of the echo, in decibels for every 100 ms, and what voice detection makes of it.
    @Test func whatIsLeft() async throws {
        let played = Array(try Speaker.say(Self.answer, "Daniel").prefix(48_000))
        for shift in [0, 480, -480] {
            for gain in [Float(0.3), 1, 2] {
                let toolkit = try await Self.toolkit.value
                let stage = EchoStage(rules: HearingRules(), canceller: toolkit.canceller)
                await toolkit.detector.reset()
                let echo = Room.echo([Float](repeating: 0, count: 480) + played).map { $0 * gain }
                let reference = [Float](repeating: 0, count: 480 + shift) + played + silence(1)
                var cleaned: [Float] = await stage.process(silence(0.5), played: nil).audio
                for start in stride(from: 0, to: echo.count - 512, by: 512) {
                    let heard = echo[start..<start + 512].map { $0 + Float.random(in: -0.0014...0.0014) }
                    cleaned += await stage.process(heard, played: Array(reference[start..<start + 512])).audio
                }
                cleaned = Array(cleaned.dropFirst(8_000))
                func levels(_ audio: [Float]) -> String {
                    stride(from: 0, to: 32_000, by: 1_600).map {
                        String(format: "%3.0f", Sound.decibels(Sound.level(audio[$0..<$0 + 1_600])))
                    }.joined(separator: " ")
                }
                var voices: [String] = []
                for start in stride(from: 0, to: 40_960, by: 4_096) {
                    var block = Array(cleaned[start..<start + 4_096])
                    if Sound.peakLevel(block) < HearingRules().gate { block = silence(0.256) }
                    voices.append(String(format: "%.2f", try await toolkit.detector.probability(of: block)))
                }
                print(
                    "LEFT shift \(shift) gain \(gain)\n echo \(levels(echo))\n left \(levels(cleaned))\n voice \(voices)"
                )
            }
        }
    }

    func run(_ one: Case) async throws -> Outcome {
        let ears = Ears(
            .always, source: Loaded(toolkit: try await Self.toolkit.value),
            voiceprints: FakeVoiceprintStore([try await Self.prints.value[one.voice]!]))
        try await ears.listen()
        ears.audio.hear(silence(1))
        try await ears.processed(1)

        let speech = try Speaker.say(one.text, one.voice)
        let onset = speech.firstIndex { abs($0) > 0.02 } ?? 0
        let loudness = Sound.level(speech.filter { abs($0) > 0.01 })
        let begin = Int(one.at * 16_000)
        let answer = try Speaker.say(Self.answer, "Daniel")
        let count = min(answer.count, begin + speech.count + 32_000)
        var played = Array(answer.prefix(count))
        let whole = Room.echo(played)
        let gain = loudness * pow(10, one.echo / 20) / Sound.level(whole.filter { abs($0) > 0.005 })
        func mix() -> [Float] {
            var mixed = Room.echo(played).map { $0 * gain + Float.random(in: -0.0014...0.0014) }
            for (index, sample) in speech.enumerated() where begin + index < count { mixed[begin + index] += sample }
            return mixed
        }
        var mixed = mix()
        ears.audio.play(true)
        let began = ears.audio.now
        await ears.hearing.ownVoice(isAudible: true)
        var outcome = Outcome()
        var seen = ears.events.count
        let step = 1_536
        for start in stride(from: 0, to: count, by: step) {
            let range = start..<min(count, start + step)
            if one.access != .nothing {
                await ears.hearing.played(
                    OwnSound(
                        samples: Array(played[range]), sampleRate: 16_000,
                        time: began + .seconds(Double(start) / 16_000)))
            }
            ears.audio.hear(
                Array(mixed[range]),
                played: one.access == .recorded ? Array(played[range]) : [Float](repeating: 0, count: range.count))
            try await ears.settled(1 + Double(range.upperBound) / 16_000)
            let time = Double(range.upperBound - begin - onset) / 16_000
            for event in ears.events[seen...] {
                switch event {
                case .speechStarted where time < 0: outcome.falseAlarms += 1
                case .speechStarted:
                    outcome.noticed = outcome.noticed ?? time
                    // As the session does it: the voice is held at once. The speaker still plays what it has.
                    let silent = min(count, range.upperBound + 800)
                    played.replaceSubrange(silent..., with: [Float](repeating: 0, count: count - silent))
                    mixed = mix()
                case .utterance(let utterance):
                    outcome.firstText = outcome.firstText ?? time
                    outcome.texts.append(utterance.text)
                    if utterance.isFinal { outcome.final = utterance }
                default: break
                }
            }
            seen = ears.events.count
        }
        await ears.hearing.ownVoice(isAudible: false)
        ears.audio.hear(silence(2), played: silence(2))
        try await ears.settled(3 + Double(count) / 16_000)
        outcome.final = ears.finals.last ?? outcome.final
        await ears.hearing.stop()
        return outcome
    }
}

/// Small speakers and a room, as numbers.
enum Room {
    static func echo(_ played: [Float]) -> [Float] {
        // Small speakers have no bass and distort a little.
        var (last, bass) = (Float(0), Float(0))
        let speaker = played.map { sample in
            bass = 0.93 * (bass + sample - last)
            last = sample
            return tanh(1.5 * bass) / 1.5
        }
        // Straight to the microphone, and then a tail of reflections of a third of a second.
        var state: UInt64 = 7
        var taps: [(delay: Int, gain: Float)] = [(320, 1)]
        for index in 0..<60 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let delay = 360 + index * 85 + Int(state >> 58)
            let sign: Float = state >> 32 & 1 == 0 ? 1 : -1
            taps.append((delay, sign * 0.35 * exp(-Float(delay) / 1_400)))
        }
        var room = [Float](repeating: 0, count: 6_400)
        for tap in taps where tap.delay < room.count { room[tap.delay] += tap.gain }
        let padded = [Float](repeating: 0, count: room.count - 1) + speaker
        let heard = vDSP.convolve(padded + [0, 0], withKernel: Array(room.reversed()))
        return Array(heard.prefix(played.count))
    }
}

extension Ears {
    /// Waits until all of this audio was heard and nothing is being recognized any more.
    func settled(_ seconds: Double) async throws {
        try await until { await self.hearing.arrived >= Int(seconds * 16_000) - 1 }
        try await until { await !self.hearing.isBusy }
    }
}

extension LiveHearing {
    /// Samples that were heard or wait for Gallium's own sound.
    var arrived: Int {
        get async { await (chain?.position ?? 0) + early.reduce(0) { $0 + $1.microphone.count } }
    }
    var isBusy: Bool { isRecognizing || unfinished > 0 }
}
