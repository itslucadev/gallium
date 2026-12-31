import Foundation
import Hearing
import Synchronization

@testable import HearingLive

let builtIn = Microphone(id: "built-in", name: "MacBook Microphone")
let headset = Microphone(id: "headset", name: "Headset")

// MARK: Audio

/// Tones stand for voices: the fake models tell them apart by their pitch.
enum Tone: Float {
    case user = 250
    case stranger = 1_000
    /// Between both, so nobody can be sure.
    case unclear = 500
}

func tone(_ tone: Tone, _ seconds: Double, level: Float = 0.3, rate: Double = 16_000) -> [Float] {
    (0..<Int(seconds * rate)).map { level * sin(2 * .pi * tone.rawValue * Float($0) / Float(rate)) }
}

func silence(_ seconds: Double, rate: Double = 16_000) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }

final class FakeCapture: AudioCapture {
    let audio: AsyncStream<CapturedAudio>
    let hasReference: Bool
    private let continuation: AsyncStream<CapturedAudio>.Continuation
    private let closed = Mutex(false)

    init(hasReference: Bool) {
        self.hasReference = hasReference
        (audio, continuation) = AsyncStream.makeStream()
    }

    var isOpen: Bool { !closed.withLock { $0 } }

    func close() {
        closed.withLock { $0 = true }
        continuation.finish()
    }

    /// The device is gone.
    func breakOff() { continuation.finish() }
    func send(_ piece: CapturedAudio) { continuation.yield(piece) }
}

/// Devices and apps that exist only in the test. Time passes only with the audio that is sent.
final class FakeAudioSystem: AudioSystem {
    private struct State {
        var situation: AudioSituation
        var observers: [UUID: @Sendable (AudioSituation) -> Void] = [:]
        var captures: [FakeCapture] = []
        var mayUseMicrophone = true
        var canTap = true
    }

    private let state: Mutex<State>

    init(microphone: Microphone? = builtIn, playing: Bool = false, headphones: Bool = false) {
        state = Mutex(
            State(
                situation: AudioSituation(
                    time: .now, microphone: microphone,
                    output: AudioOutput(isHeadphones: headphones, isRunning: playing))))
    }

    var now: ContinuousClock.Instant { state.withLock { $0.situation.time } }
    var captures: [FakeCapture] { state.withLock { $0.captures } }
    var open: [FakeCapture] { captures.filter(\.isOpen) }

    func deny() { state.withLock { $0.mayUseMicrophone = false } }
    func forbidTap() { state.withLock { $0.canTap = false } }
    func mayUseMicrophone() async -> Bool { state.withLock { $0.mayUseMicrophone } }

    func watch(_ report: @escaping @Sendable (AudioSituation) -> Void) -> SituationWatching {
        let id = UUID()
        state.withLock {
            report($0.situation)
            $0.observers[id] = report
        }
        return SituationWatching { [weak self] in self?.state.withLock { $0.observers[id] = nil } }
    }

    func open(withReference: Bool) throws -> any AudioCapture {
        try state.withLock { state in
            guard state.situation.microphone != nil else { throw CaptureError.noMicrophone }
            guard state.canTap || !withReference else { throw CaptureError.failed }
            let capture = FakeCapture(hasReference: withReference)
            state.captures.append(capture)
            return capture
        }
    }

    /// Changes the situation after some time without audio.
    func change(after seconds: Double = 0, _ change: (inout AudioSituation) -> Void = { _ in }) {
        state.withLock { state in
            var new = AudioSituation(
                time: state.situation.time + .seconds(seconds), microphone: state.situation.microphone,
                output: state.situation.output, processes: state.situation.processes,
                isAsleep: state.situation.isAsleep)
            change(&new)
            state.situation = new
            for report in state.observers.values { report(new) }
        }
    }

    func play(_ isPlaying: Bool, headphones: Bool = false) {
        change { $0.output = AudioOutput(isHeadphones: headphones, isRunning: isPlaying) }
    }

    /// Sends audio to every open microphone in pieces of 32 ms.
    func hear(_ samples: [Float], played: [Float]? = nil, rate: Double = 16_000) {
        let size = Int(rate * 0.032)
        for start in stride(from: 0, to: samples.count, by: size) {
            let range = start..<min(start + size, samples.count)
            let time = now
            for capture in open {
                let reference = played.map { Array($0[range]) } ?? [Float](repeating: 0, count: range.count)
                capture.send(
                    CapturedAudio(
                        microphone: Array(samples[range]), reference: capture.hasReference ? reference : nil,
                        sampleRate: rate, time: time))
            }
            state.withLock { state in
                state.situation = AudioSituation(
                    time: time + .seconds(Double(range.count) / rate), microphone: state.situation.microphone,
                    output: state.situation.output, processes: state.situation.processes,
                    isAsleep: state.situation.isAsleep)
            }
        }
    }
}

// MARK: Models

/// What the fake models were asked, to see that silence costs nothing.
final class ModelCalls: Sendable {
    let recognized = Mutex<[Double]>([])
    /// How often something was recognized after a clip.
    let afterClip = Mutex(0)
    let embedded = Mutex(0)
    let loaded = Mutex<[Set<ModelPart>]>([])
}

struct FakeDetector: SpeechDetector {
    /// For a Mac that is too busy to keep up.
    var delay = Duration.zero

    func probability(of block: [Float]) async throws -> Float {
        if delay > .zero { try await Task.sleep(for: delay) }
        return Sound.level(block) > 0.02 ? 1 : 0
    }
    func reset() async {}
}

/// Writes how long the audio was, or a fixed text.
struct FakeRecognizer: SpeechRecognizer {
    let calls: ModelCalls
    var text: String?

    func text(of audio: [Float], speech: UUID) async throws -> String {
        let seconds = Double(audio.count) / 16_000
        calls.recognized.withLock { $0.append(seconds) }
        return text ?? "heard \(String(format: "%.1f", seconds))"
    }

    func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
        guard clip != nil else { return Recognition(text: try await text(of: audio, speech: UUID()), confidence: 0.5) }
        calls.afterClip.withLock { $0 += 1 }
        return Recognition(text: "after a clip", confidence: 0.9)
    }
}

struct FakeClips: LanguageClips {
    func ready() async -> [[Float]] { [[1], [2]] }
}

struct FakeEmbedder: VoiceEmbedder {
    let calls: ModelCalls

    func embedding(of speech: [Float]) async throws -> [Float] {
        calls.embedded.withLock { $0 += 1 }
        func strength(_ tone: Tone) -> Float {
            var (a, b) = (Float(0), Float(0))
            for (index, sample) in speech.enumerated() {
                let phase = 2 * Float.pi * tone.rawValue * Float(index % 16_000) / 16_000
                a += sample * sin(phase)
                b += sample * cos(phase)
            }
            return (a * a + b * b).squareRoot() / Float(speech.count)
        }
        let unclear = strength(.unclear)
        return [strength(.user) + unclear * 0.25, strength(.stranger) + unclear]
    }
}

/// Removes the reference exactly, but only if it comes 40 ms ahead, and keeps 256 samples back like the real one.
actor FakeCanceller: EchoCanceller {
    private var ahead = [Float](repeating: 0, count: 640)
    private var inside: [Float]?

    func cancel(microphone: [Float], reference: [Float]) -> [Float] {
        ahead += reference
        let cleaned = zip(microphone, ahead).map { $0 - $1 }
        ahead.removeFirst(microphone.count)
        let all = (inside ?? []) + cleaned
        inside = Array(all.suffix(256))
        return Array(all.dropLast(256))
    }

    func finish() -> [Float] {
        defer {
            inside = nil
            ahead = [Float](repeating: 0, count: 640)
        }
        return inside ?? []
    }
}

struct FakeModels: HearingModelSource {
    let calls = ModelCalls()
    var text: String?
    var problem: (any Error)?
    var progress: [Double] = []
    var delay = Duration.zero
    var clips: any LanguageClips = NoClips()

    func load(
        _ parts: Set<ModelPart>, progress report: @escaping @Sendable (Double) -> Void
    ) async throws -> HearingToolkit {
        progress.forEach(report)
        if let problem { throw problem }
        calls.loaded.withLock { $0.append(parts) }
        return HearingToolkit(
            detector: FakeDetector(delay: delay), recognizer: FakeRecognizer(calls: calls, text: text),
            canceller: parts.contains(.canceller) ? FakeCanceller() : nil,
            embedder: parts.contains(.embedder) ? FakeEmbedder(calls: calls) : nil, clips: clips)
    }
}

/// Models that are loaded only when the test says so.
actor SlowModels: HearingModelSource {
    private let models = FakeModels()
    private var isReady = false
    private(set) var isAsked = false

    func finish() { isReady = true }

    func load(
        _ parts: Set<ModelPart>, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> HearingToolkit {
        isAsked = true
        while !isReady { try await Task.sleep(for: .milliseconds(1)) }
        return try await models.load(parts, progress: progress)
    }
}

final class FakeVoiceprintStore: VoiceprintStore {
    private let prints: Mutex<[Voiceprint]>

    init(_ prints: [Voiceprint] = []) { self.prints = Mutex(prints) }

    func load() throws -> [Voiceprint] { prints.withLock { $0 } }
    func save(_ new: [Voiceprint]) throws { prints.withLock { $0 = new } }

    static func user(on microphone: Microphone = builtIn) -> FakeVoiceprintStore {
        FakeVoiceprintStore([Voiceprint(microphone: microphone, embeddings: [[1, 0]])!])
    }
}

// MARK: The whole

/// Hearing with fake devices and models, and everything it reported.
final class Ears: Sendable {
    let audio: FakeAudioSystem
    let models: FakeModels
    let hearing: LiveHearing
    private let received = Mutex<[HearingEvent]>([])
    private let failure = Mutex<(any Error)?>(nil)
    private let hasEnded = Mutex(false)

    init(
        _ mode: ListeningMode, audio: FakeAudioSystem = FakeAudioSystem(), models: FakeModels = FakeModels(),
        source: (any HearingModelSource)? = nil, voiceprints: FakeVoiceprintStore = FakeVoiceprintStore(),
        rules: HearingRules = HearingRules(), known: KnownApps = KnownApps()
    ) {
        self.audio = audio
        self.models = models
        hearing = LiveHearing(
            mode: mode, audio: audio, models: source ?? models, voiceprints: voiceprints, rules: rules,
            known: known)
    }

    var events: [HearingEvent] { received.withLock { $0 } }
    var error: (any Error)? { failure.withLock { $0 } }
    var isEnded: Bool { hasEnded.withLock { $0 } }
    var utterances: [Utterance] {
        events.compactMap { if case .utterance(let utterance) = $0 { utterance } else { nil } }
    }
    var finals: [Utterance] { utterances.filter(\.isFinal) }
    var snapshot: ListeningSnapshot { hearing.snapshot.value }

    func start() async {
        hasEnded.withLock { $0 = false }
        let events = hearing.start()
        Task {
            do {
                for try await event in events { received.withLock { $0.append(event) } }
            } catch {
                failure.withLock { $0 = error }
            }
            hasEnded.withLock { $0 = true }
        }
    }

    /// Waits until this much audio has arrived since the microphone was opened.
    func processed(_ seconds: Double) async throws {
        try await until { await Double(self.hearing.chain?.position ?? 0) >= seconds * 16_000 - 1 }
    }

    /// Starts and waits until the microphone is open.
    func listen() async throws {
        await start()
        try await until { !self.audio.open.isEmpty }
    }
}

struct TimedOut: Error {}

/// Waits for something that other tasks do; the limit is only reached when it never happens.
func until(seconds: Int = 30, _ condition: @Sendable () async -> Bool) async throws {
    for _ in 0..<seconds * 200 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    throw TimedOut()
}
