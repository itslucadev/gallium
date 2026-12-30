import Core
import Downloads
import Foundation
import LocalRuntime

/// Any model that llama.cpp can let hear, in a process of its own.
actor LlamaRecognizer: SpeechRecognizer {
    /// Shorter audio is filled up with silence.
    private static let shortest = HearingRules.sampleRate / 2
    /// Longer speech is cut where it is quietest, and what lies before that is not heard again. Every call would take
    /// longer than the one before, up to many seconds.
    private static let longest = 14 * HearingRules.sampleRate
    private static let cutFrom = 7 * HearingRules.sampleRate
    private static let cutTo = 12 * HearingRules.sampleRate
    /// For one answer.
    private static let patience = Duration.seconds(10)

    /// Gets a wave file and the most tokens the answer may have.
    private let transcribe: @Sendable (_ wave: Data, _ longest: Int) async throws -> String
    private var done: Beginning?

    /// What was already understood of long speech.
    private struct Beginning {
        let speech: UUID
        var count = 0
        var text = ""
    }

    init(transcribe: @escaping @Sendable (_ wave: Data, _ longest: Int) async throws -> String) {
        self.transcribe = transcribe
    }

    /// Starts the program and makes it hear something, because the first time takes longest.
    /// - Parameter ears: The part of the model that turns sound into what the weights understand.
    static func start(models: URL, weights: ModelFile, ears: ModelFile, place: URL) async throws -> RunningRecognizer {
        // The program reads them without any checks of its own.
        for file in [weights, ears] where try !file.isRight(at: place.appending(path: file.path)) {
            throw Problem.unavailable(service: ModelPart.service)
        }
        func path(_ file: ModelFile) -> String { place.appending(path: file.path).path(percentEncoded: false) }
        let llama = LlamaProgram(folder: models, service: ModelPart.service)
        try await llama.fetch()
        let server = try LocalServer(
            try await llama.program(),
            arguments: [
                "--model", path(weights), "--mmproj", path(ears), "--offline",
                "--no-ui", "--no-slots", "--ctx-size", "2048", "--parallel", "1", "--gpu-layers", "99",
                "--cache-ram", "0",
            ], service: ModelPart.service)
        let recognizer = LlamaRecognizer { try await server.transcribe($0, longest: $1, limit: patience) }
        do {
            try await server.waitUntilReady(.seconds(60))
            _ = try await recognizer.text(of: [Float](repeating: 0, count: HearingRules.sampleRate))
        } catch {
            server.stop()
            throw error
        }
        return RunningRecognizer(recognizer: recognizer) {
            server.stop()
            await server.waitUntilGone()
        }
    }

    func text(of audio: [Float], speech: UUID) async throws -> String {
        var before = Beginning(speech: speech)
        if let done, done.speech == speech, done.count <= audio.count { before = done }
        while audio.count - before.count > Self.longest {
            let cut = Self.quietest(in: audio, from: before.count + Self.cutFrom, to: before.count + Self.cutTo)
            let text = try await text(of: Array(audio[before.count..<cut]))
            before = Beginning(speech: speech, count: cut, text: Self.joined(before.text, text))
            done = before
        }
        return Self.joined(before.text, try await text(of: Array(audio[before.count...])))
    }

    /// Clips are not used: what such a model makes of them nobody has measured, and it does not say how sure it is.
    func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
        Recognition(text: try await text(of: audio), confidence: 1)
    }

    private func text(of audio: [Float]) async throws -> String {
        let padded = audio + [Float](repeating: 0, count: max(0, Self.shortest - audio.count))
        // Nobody says more than about six tokens a second. A model that repeats itself would go on for ever.
        let longest = 24 + padded.count * 8 / HearingRules.sampleRate
        let answer = try await transcribe(Self.wave(padded), longest)
        // Some files lack what tells the program to leave out the notes of the model: "language German<asr_text>Hallo".
        let words = answer.split(separator: "<asr_text>", maxSplits: 1, omittingEmptySubsequences: false).last ?? ""
        return words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func joined(_ first: String, _ second: String) -> String {
        [first, second].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The middle of the quietest 200 ms.
    private static func quietest(in audio: [Float], from: Int, to: Int) -> Int {
        let size = HearingRules.sampleRate / 5
        let starts = stride(from: from, to: to - size, by: size / 4)
        let best = starts.min { Sound.level(audio[$0..<$0 + size]) < Sound.level(audio[$1..<$1 + size]) }
        return (best ?? from) + size / 2
    }

    /// 16 bits, one channel, 16 kHz.
    static func wave(_ audio: [Float]) -> Data {
        let rate = HearingRules.sampleRate
        var data = Data(capacity: 44 + audio.count * 2)
        func add<Number: FixedWidthInteger>(_ number: Number) {
            withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        add(UInt32(36 + audio.count * 2))
        data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16))
        add(UInt16(1))
        add(UInt16(1))
        add(UInt32(rate))
        add(UInt32(rate * 2))
        add(UInt16(2))
        add(UInt16(16))
        data.append(contentsOf: "data".utf8)
        add(UInt32(audio.count * 2))
        for sample in audio { add(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
