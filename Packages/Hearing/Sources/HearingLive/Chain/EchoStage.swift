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
        guard let canceller, let played else {
            var output = await drain()
            output.audio += heard
            return output
        }
        microphone += heard
        reference += played

        // Pairing the microphone with a later reference is the same as delaying the microphone.
        let lead = rules.referenceLead
        let ready = min(microphone.count, reference.count - lead) / Self.hop * Self.hop
        guard ready > 0 else { return Output() }
        let ahead = Array(reference[lead..<lead + ready])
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
