import Foundation

/// 256 ms of cleaned audio.
struct HeardBlock: Sendable {
    let audio: [Float]
    let speechProbability: Float
    let began: ContinuousClock.Instant
    let ended: ContinuousClock.Instant
    /// Position of its end in all audio of this chain.
    let end: Int
    /// Whether what the Mac played was recorded along with all of it, and for a moment before.
    let hasReference: Bool
}

/// Echo cancelling, level gate and voice detection for one uninterrupted stretch of audio.
actor ListeningChain {
    private let rules: HearingRules
    private let detector: any SpeechDetector
    private let echo: EchoStage
    private let level: @Sendable (Float) -> Void

    private var resamplers: (rate: Double, microphone: Resampler, reference: Resampler)?
    private var isFirst = true
    /// When the last piece ended, to recognize what two overlapping microphones both recorded.
    private var end: ContinuousClock.Instant?
    /// Samples at 16 kHz that went in, and out in whole blocks.
    private(set) var position = 0
    private var blocksEnd = 0
    private var waiting: [Float] = []
    /// Cleaned audio that no block is full of yet. Empty while the gate has to look at it first.
    var rest: [Float] { isGated ? [] : waiting }
    private var isGated = false
    /// The position from which on a reference was recorded without a break.
    private var referenceBegan: Int?
    private var metered: [Float] = []

    init(rules: HearingRules, toolkit: HearingToolkit, level: @escaping @Sendable (Float) -> Void = { _ in }) {
        self.rules = rules
        self.level = level
        detector = toolkit.detector
        echo = EchoStage(rules: rules, canceller: toolkit.canceller)
    }

    func take(_ piece: CapturedAudio) async throws -> [HeardBlock] {
        if isFirst {
            isFirst = false
            await detector.reset()
        }
        guard let piece = withoutOverlap(piece), let input = resample(piece) else { return [] }
        let ended = piece.time + .seconds(Double(piece.microphone.count) / piece.sampleRate)
        end = ended
        referenceBegan = input.reference == nil || piece.isReferenceOwn ? nil : referenceBegan ?? position
        position += input.microphone.count

        let cleaned = await echo.process(input.microphone, played: input.reference)
        meter(cleaned.audio)
        waiting += cleaned.audio
        isGated = isGated || cleaned.wasCancelled

        var blocks: [HeardBlock] = []
        let size = SpeechBlock.size
        while waiting.count >= size {
            var audio = Array(waiting[..<size])
            waiting.removeFirst(size)
            blocksEnd += size
            if isGated, Sound.peakLevel(audio) < rules.gate { audio = [Float](repeating: 0, count: size) }
            isGated = cleaned.wasCancelled
            let probability = try await detector.probability(of: audio)
            let blockEnd = ended - Self.duration(of: position - blocksEnd)
            blocks.append(
                HeardBlock(
                    audio: audio, speechProbability: probability, began: blockEnd - Self.duration(of: size),
                    ended: blockEnd, end: blocksEnd,
                    hasReference: referenceBegan.map { blocksEnd - size >= $0 + rules.referenceSettles } ?? false))
        }
        return blocks
    }

    static func duration(of samples: Int) -> Duration { .seconds(Double(samples) / Double(HearingRules.sampleRate)) }

    /// While the microphone is opened anew with or without the reference, both record for a moment.
    private func withoutOverlap(_ piece: CapturedAudio) -> CapturedAudio? {
        guard let end else { return piece }
        let overlap = piece.time.duration(to: end) / .seconds(1)
        // Less is only the jitter of the clocks.
        guard overlap > 0.02 else { return piece }
        let count = Int((overlap * piece.sampleRate).rounded())
        guard count < piece.microphone.count else { return nil }
        return CapturedAudio(
            microphone: Array(piece.microphone[count...]), reference: piece.reference.map { Array($0[count...]) },
            isReferenceOwn: piece.isReferenceOwn,
            sampleRate: piece.sampleRate, time: end)
    }

    private func resample(_ piece: CapturedAudio) -> (microphone: [Float], reference: [Float]?)? {
        if resamplers?.rate != piece.sampleRate {
            guard let microphone = Resampler(from: piece.sampleRate), let reference = Resampler(from: piece.sampleRate)
            else { return nil }
            resamplers = (piece.sampleRate, microphone, reference)
        }
        guard let resamplers else { return nil }
        // The second one always runs, so that both stay in step.
        let silence = [Float](repeating: 0, count: piece.microphone.count)
        let reference = resamplers.reference.resample(piece.reference ?? silence)
        return (resamplers.microphone.resample(piece.microphone), piece.reference == nil ? nil : reference)
    }

    private func meter(_ audio: [Float]) {
        metered += audio
        while metered.count >= 512 {
            level(Sound.meter(Array(metered[..<512])))
            metered.removeFirst(512)
        }
    }
}
