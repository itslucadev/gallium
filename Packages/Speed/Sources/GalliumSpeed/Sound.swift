import AVFoundation
import Foundation
import Hearing
import Synchronization

@testable import HearingLive
@testable import VoiceLive

/// A sentence read by a system voice, straight into memory. Nothing is audible.
struct SpokenSentence: Sendable {
    let samples: [Float]
    /// Where the first word begins and the last one ends.
    let onset: Int
    let end: Int

    static let rate = 16_000

    init(_ text: String, voice: String) throws {
        let file = URL.temporaryDirectory.appending(path: "gallium-speed-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-o", file.path, "--data-format=LEF32@\(Self.rate)", text]
        try process.run()
        process.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try audio.read(into: buffer)
        guard let data = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
        onset = samples.firstIndex { abs($0) > 0.01 } ?? 0
        end = samples.lastIndex { abs($0) > 0.01 } ?? samples.count
    }
}

/// A microphone in a quiet room that delivers audio as fast as a real one. Nothing else on this Mac makes a sound.
final class FileMicrophone: AudioSystem {
    private static let device = Microphone(id: "file", name: "File")
    /// The real one delivers 512 frames at 48 kHz.
    private static let piece = 171

    private struct State {
        var waiting: ArraySlice<Float> = []
        /// Set when the last word of what is waiting was recorded.
        var end: Int?
        var ended: ContinuousClock.Instant?
        var began: ContinuousClock.Instant?
    }

    private let state = Mutex(State())

    /// When the last word was over; nil before.
    var ended: ContinuousClock.Instant? { state.withLock { $0.ended } }
    var began: ContinuousClock.Instant? { state.withLock { $0.began } }

    func speak(_ sentence: SpokenSentence) {
        state.withLock {
            $0 = State(waiting: sentence.samples[...], end: sentence.end)
        }
    }

    func mayUseMicrophone() async -> Bool { true }

    func situations() -> AsyncStream<AudioSituation> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    continuation.yield(
                        AudioSituation(
                            time: .now, microphone: Self.device,
                            output: AudioOutput(isHeadphones: false, isRunning: false)))
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func open(withReference: Bool) throws -> any AudioCapture {
        FileCapture(hasReference: withReference) { [self] time in next(at: time) }
    }

    private func next(at time: ContinuousClock.Instant) -> [Float] {
        let sound = state.withLock { state in
            let sound = state.waiting.prefix(Self.piece)
            if state.began == nil, !sound.isEmpty { state.began = time }
            if let end = state.end, sound.indices.contains(end) {
                state.ended = time + .seconds(Double(end - sound.startIndex) / Double(SpokenSentence.rate))
            }
            state.waiting = state.waiting.dropFirst(Self.piece)
            return Array(sound)
        }
        // About -62 dBFS of noise, as in a quiet room.
        return (0..<Self.piece).map { ($0 < sound.count ? sound[$0] : 0) + Float.random(in: -0.0014...0.0014) }
    }

    private final class FileCapture: AudioCapture {
        let audio: AsyncStream<CapturedAudio>
        private let isOpen = Mutex(true)

        init(hasReference: Bool, next: @escaping @Sendable (ContinuousClock.Instant) -> [Float]) {
            let (stream, continuation) = AsyncStream<CapturedAudio>.makeStream()
            audio = stream
            let thread = Thread { [weak self] in
                var time = ContinuousClock.now
                while self?.isOpen.withLock({ $0 }) == true {
                    let samples = next(time)
                    let end = time + .seconds(Double(samples.count) / Double(SpokenSentence.rate))
                    let wait = end - .now
                    if wait > .zero { Thread.sleep(forTimeInterval: wait / .seconds(1)) }
                    continuation.yield(
                        CapturedAudio(
                            microphone: samples,
                            reference: hasReference ? [Float](repeating: 0, count: samples.count) : nil,
                            sampleRate: Double(SpokenSentence.rate), time: time))
                    time = end
                }
                continuation.finish()
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        func close() { isOpen.withLock { $0 = false } }
    }
}

/// Takes the sound of the voice at the pace of a speaker, plays nothing and remembers when the first of it came.
final class SilentSpeaker: VoiceLive.AudioOutput {
    private let state = Mutex<
        (first: ContinuousClock.Instant?, loud: [ContinuousClock.Instant], task: Task<Void, Never>?)
    >(
        (nil, [], nil))

    var firstSound: ContinuousClock.Instant? { state.withLock { $0.first } }
    /// Every 10 ms with sound.
    var loud: [ContinuousClock.Instant] { state.withLock { $0.loud } }

    func start(_ source: @escaping SoundSource) async throws {
        let task = Task.detached(priority: .userInitiated) { [self] in
            var samples = [Float](repeating: 0, count: 240)
            var next = ContinuousClock.now
            while !Task.isCancelled {
                let isLoud = samples.withUnsafeMutableBufferPointer { buffer in
                    source(buffer, mach_absolute_time())
                    return buffer.contains { abs($0) > 0.01 }
                }
                if isLoud {
                    state.withLock {
                        $0.first = $0.first ?? .now
                        $0.loud.append(.now)
                    }
                }
                next += .milliseconds(10)
                try? await Task.sleep(until: next)
            }
        }
        state.withLock { state in
            state.task?.cancel()
            state.task = task
        }
    }

    func stop() async { state.withLock { $0.task?.cancel() } }
}
