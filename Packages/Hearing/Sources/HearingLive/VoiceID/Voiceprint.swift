import Accelerate
import Foundation
import Hearing

/// What is kept of an enrolled voice: a direction with 256 numbers, no audio.
struct Voiceprint: Sendable, Codable, Equatable {
    let microphone: Microphone
    let direction: [Float]
    /// The `EnrollmentSentences.version` it was made with.
    let sentences: Int

    /// The mean of several sentences.
    init?(microphone: Microphone, embeddings: [[Float]]) {
        guard let direction = Self.mean(embeddings) else { return nil }
        self.microphone = microphone
        self.direction = direction
        sentences = EnrollmentSentences.version
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        microphone = try values.decode(Microphone.self, forKey: .microphone)
        direction = try values.decode([Float].self, forKey: .direction)
        // The first ones were saved without it.
        sentences = try values.decodeIfPresent(Int.self, forKey: .sentences) ?? 1
    }

    static func mean(_ embeddings: [[Float]]) -> [Float]? {
        guard var sum = embeddings.first.map({ [Float](repeating: 0, count: $0.count) }) else { return nil }
        for embedding in embeddings where embedding.count == sum.count {
            vDSP.add(sum, normalized(embedding), result: &sum)
        }
        return normalized(sum)
    }

    /// Cosine, -1 to 1.
    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? vDSP.dot(normalized(a), normalized(b)) : 0
    }

    private static func normalized(_ values: [Float]) -> [Float] {
        vDSP.divide(values, max(vDSP.sumOfSquares(values).squareRoot(), 1e-9))
    }
}

/// The voiceprints that count for the current microphone, and how to compare with them.
struct VoiceCheck: Sendable {
    let state: VoiceIDState
    /// One made with older sentences is among those that count.
    let isOld: Bool
    private let prints: [Voiceprint]
    private let rules: HearingRules

    /// Without a voiceprint for this microphone those of the others count, rather than confirming everybody.
    init(_ all: [Voiceprint], microphone: Microphone?, rules: HearingRules) {
        let own = all.filter { $0.microphone.id == microphone?.id }
        prints = own.isEmpty ? all : own
        state = all.isEmpty ? .everyVoice : own.isEmpty && microphone != nil ? .enrolledElsewhere : .enrolled
        isOld = prints.contains { $0.sentences < EnrollmentSentences.version }
        self.rules = rules
    }

    var isNeeded: Bool { !prints.isEmpty }

    /// - Parameter speech: Only the parts in which someone speaks, joined.
    func match(_ speech: [Float], with embedder: any VoiceEmbedder) async throws -> VoiceMatch {
        guard isNeeded else { return .notChecked }
        guard speech.count >= rules.leastForVoice else { return .tooShort }
        let embedding = try await embedder.embedding(of: Array(speech.suffix(rules.mostForVoice)))
        let score = prints.map { Voiceprint.similarity($0.direction, embedding) }.max() ?? 0
        if score >= rules.voiceThreshold { return .confirmed }
        let isShort = speech.count < rules.enoughForVoice
        return score < (isShort ? rules.shortStrangerThreshold : rules.strangerThreshold) ? .rejected : .tooShort
    }
}
