import Hearing

/// Takes the sound of the Mac out of the microphone. Every sample that goes in comes out once and in order, so that
/// positions keep their meaning, but with a reference up to 1200 samples later.
actor EchoStage {
    struct Output: Sendable {
        var audio: [Float] = []
        /// Whether some of it went through the canceller.
        var wasCancelled = false
    }

    private static let hop = 256

    private let rules: HearingRules
    private let canceller: (any EchoCanceller)?
    private var microphone: [Float] = []
    private var reference: [Float] = []
    /// The microphone is delayed by silence put before it; this much of it still has to be taken out again.
    private var inserted: Int?
    private var isRunning = false
    /// The canceller may still hold something from before.
    private var isFresh = true
    /// Samples since the Mac was last audible.
    private var silence = Int.max

    init(rules: HearingRules, canceller: (any EchoCanceller)?) {
        self.rules = rules
        self.canceller = canceller
    }

    /// - Parameter played: Nil while no reference is recorded.
    func process(_ heard: [Float], played: [Float]?) async -> Output {
        guard canceller != nil, let played else {
            var output = await drain()
            output.audio += heard
            return output
        }
        if inserted == nil {
            // The canceller has to see the reference from its first sample, or the echo of its beginning stays.
            inserted = rules.referenceLead
            microphone = [Float](repeating: 0, count: rules.referenceLead)
        }
        microphone += heard
        reference += played
        return withoutInserted(await cancel())
    }

    private func cancel() async -> Output {
        guard let canceller else { return Output() }
        let ready = min(microphone.count, reference.count) / Self.hop * Self.hop
        guard ready > 0 else { return Output() }
        let ahead = Array(reference[..<ready])
        let current = Array(microphone[..<ready])
        microphone.removeFirst(ready)
        reference.removeFirst(ready)

        let isAudible = ahead.contains { abs($0) > rules.referenceSilence }
        silence = isAudible ? 0 : silence.addingReportingOverflow(ready).overflow ? .max : silence + ready
        guard silence < rules.referenceTail else {
            var output = await finish()
            output.audio += current
            return output
        }
        if isFresh {
            isFresh = false
            _ = try? await canceller.finish()
        }
        do {
            let audio = try await canceller.cancel(microphone: current, reference: ahead)
            isRunning = true
            return Output(audio: audio, wasCancelled: true)
        } catch {
            isRunning = false
            return Output(audio: current)
        }
    }

    private func withoutInserted(_ output: Output) -> Output {
        guard let left = inserted, left > 0 else { return output }
        let count = min(left, output.audio.count)
        inserted = left - count
        return Output(audio: Array(output.audio.dropFirst(count)), wasCancelled: output.wasCancelled)
    }

    /// Everything that was held back, for the end of the reference.
    func drain() async -> Output {
        var output = Output()
        if isRunning, let canceller, !microphone.isEmpty {
            let whole = microphone.count / Self.hop * Self.hop
            let silent = [Float](repeating: 0, count: whole)
            if whole > 0,
                let audio = try? await canceller.cancel(microphone: Array(microphone[..<whole]), reference: silent)
            {
                output.audio = audio
                microphone.removeFirst(whole)
            }
        }
        let rest = await finish()
        output.audio += rest.audio
        output.wasCancelled = output.wasCancelled || rest.wasCancelled
        output.audio += microphone
        output = withoutInserted(output)
        inserted = nil
        microphone = []
        reference = []
        silence = .max
        return output
    }

    private func finish() async -> Output {
        guard isRunning, let canceller else { return Output() }
        isRunning = false
        return Output(audio: (try? await canceller.finish()) ?? [], wasCancelled: true)
    }
}
