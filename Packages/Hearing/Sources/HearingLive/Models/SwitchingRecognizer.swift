import Foundation
import Synchronization

/// The recognizer in use. It can be replaced at any time, also while it recognizes something.
final class SwitchingRecognizer: SpeechRecognizer {
    struct Current: Sendable {
        let number: Int
        let running: RunningRecognizer
    }

    typealias Replace = @Sendable (_ failed: Int) async -> Bool

    private let state = Mutex<Current?>(nil)
    private let replace = Mutex<Replace>({ _ in false })

    /// `replace` puts another one in place of the one with this number, which failed. It returns whether there is one.
    func whenOneFails(_ replace: @escaping Replace) { self.replace.withLock { $0 = replace } }

    var current: Current? { state.withLock { $0 } }

    /// Returns its number.
    func set(_ running: RunningRecognizer) -> Int {
        state.withLock { state in
            let number = (state?.number ?? 0) + 1
            state = Current(number: number, running: running)
            return number
        }
    }

    func text(of audio: [Float], speech: UUID) async throws -> String {
        try await ask { try await $0.text(of: audio, speech: speech) }
    }

    func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
        try await ask { try await $0.recognition(of: audio, after: clip) }
    }

    /// The same speech goes to the next one if this one fails or was just replaced, so that nothing is lost.
    private func ask<Answer: Sendable>(
        _ question: (any SpeechRecognizer) async throws -> Answer
    ) async throws -> Answer {
        guard let first = current else { throw CancellationError() }
        do {
            return try await question(first.running.recognizer)
        } catch {
            try Task.checkCancellation()
            let replace = replace.withLock { $0 }
            guard await replace(first.number), let next = current, next.number != first.number else { throw error }
            return try await question(next.running.recognizer)
        }
    }
}

/// The clips, as long as the recognizer in use needs them.
struct ClipsWhereNeeded: LanguageClips {
    let clips: any LanguageClips
    let recognizer: SwitchingRecognizer

    func ready() async -> [[Float]] {
        recognizer.current?.running.usesClips == true ? await clips.ready() : []
    }
}
