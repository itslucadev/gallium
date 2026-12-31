import FluidAudio
import Foundation

/// Parakeet TDT 0.6B v3, or a model that was trained further from it.
actor ParakeetRecognizer: SpeechRecognizer {
    private static let shortest = HearingRules.sampleRate
    /// Silence between a clip and what follows.
    private static let afterClip = 4_800

    private let manager: AsrManager
    /// Keeps what was already decoded of speech longer than 15 s.
    private var reuse: (speech: UUID, context: BatchWindowReuseContext)?

    init(folder: URL, version: AsrModelVersion) async throws {
        // The first time the Neural Engine prepares the model for many seconds, too long for a shared thread.
        let models = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try AsrModels.loadLocal(from: folder, version: version) })
            }
        }
        manager = AsrManager(models: models)
    }

    func text(of audio: [Float], speech: UUID) async throws -> String {
        if reuse?.speech != speech { reuse = (speech, BatchWindowReuseContext()) }
        var state = TdtDecoderState.make()
        let padding = [Float](repeating: 0, count: max(0, Self.shortest - audio.count))
        return try await manager.transcribe(audio + padding, decoderState: &state, reuse: reuse?.context).text
    }

    func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
        let before = clip.map { $0 + [Float](repeating: 0, count: Self.afterClip) } ?? []
        let padding = [Float](repeating: 0, count: max(0, Self.shortest - audio.count))
        var state = TdtDecoderState.make()
        let result = try await manager.transcribe(before + audio + padding, decoderState: &state)
        var tokens = result.tokenTimings ?? []
        if clip != nil {
            // The time of a word is not exact, and the end of the clip may still come late: a full stop, half a word.
            let end = Double(before.count) / Double(HearingRules.sampleRate) - 0.1
            tokens = Array(tokens.drop { $0.startTime < end || !Self.beginsWord($0.token) })
        }
        let text = tokens.map(\.token).joined().replacing("▁", with: " ")
        let confidence = tokens.map(\.confidence).reduce(0, +) / Float(max(tokens.count, 1))
        return Recognition(text: text.trimmingCharacters(in: .whitespaces), confidence: confidence)
    }

    private static func beginsWord(_ token: String) -> Bool { token.hasPrefix("▁") || token.hasPrefix(" ") }
}
