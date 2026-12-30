import Core
import Downloads
import Foundation
import LocalRuntime

/// Qwen3-ASR in llama.cpp, a process of its own. It writes down which language it heard and then the words.
actor QwenRecognizer: SpeechRecognizer {
    /// Shorter audio is filled up with silence.
    private static let shortest = HearingRules.sampleRate / 2
    private static let enoughForAnyLanguage = 4 * HearingRules.sampleRate
    /// Longer speech is cut where it is quietest, and what lies before that is not heard again. Every call would take
    /// longer than the one before, up to many seconds.
    private static let longest = 14 * HearingRules.sampleRate
    private static let cutFrom = 7 * HearingRules.sampleRate
    private static let cutTo = 12 * HearingRules.sampleRate

    private let ask: @Sendable (QwenQuestion) async throws -> Data
    /// What the user may speak, by the names the model uses. Of a short command it often takes the language wrong.
    private let languages: [String]
    /// From here on the first guess of the language counts.
    private let sureOfLanguage: Float
    private var done: Beginning?

    /// What was already understood of long speech.
    private struct Beginning {
        let speech: UUID
        var count = 0
        var text = ""
    }

    init(
        languages: [String], sureOfLanguage: Float = 0.9,
        ask: @escaping @Sendable (QwenQuestion) async throws -> Data
    ) {
        self.languages = languages
        self.sureOfLanguage = sureOfLanguage
        self.ask = ask
    }

    /// For one answer.
    static let patience = Duration.seconds(10)

    /// - Parameter ears: The part of the model that turns sound into what the weights understand.
    static func arguments(weights: URL, ears: URL) -> [String] {
        [
            "--model", weights.path(percentEncoded: false), "--mmproj", ears.path(percentEncoded: false),
            "--host", "127.0.0.1", "--port", "0", "--offline", "--no-ui", "--no-slots", "--ctx-size", "2048",
            "--parallel", "1", "--gpu-layers", "99", "--cache-ram", "0",
        ]
    }

    /// Starts the program and makes it hear something, because the first time takes longest.
    static func start(models: URL, files: URL) async throws -> RunningRecognizer {
        let weights = ModelPackage.qwen.files.map { files.appending(path: $0.path) }
        // The program reads them without any checks of its own.
        for (file, url) in zip(ModelPackage.qwen.files, weights) where try ModelStore.checksum(of: url) != file.sha256 {
            throw Problem.unavailable(service: ModelPart.service)
        }
        let llama = LlamaProgram(folder: models, service: ModelPart.service)
        try await llama.fetch()
        let server = try LocalServer(
            try await llama.program(),
            arguments: arguments(weights: weights[0], ears: weights[1]), service: ModelPart.service)
        let recognizer = QwenRecognizer(languages: QwenLanguage.ofUser()) {
            try await server.ask($0, limit: patience)
        }
        do {
            try await server.waitUntilReady(.seconds(60))
            _ = try await recognizer.recognition(of: [Float](repeating: 0, count: HearingRules.sampleRate))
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
            let text = try await recognition(of: Array(audio[before.count..<cut])).text
            before = Beginning(speech: speech, count: cut, text: Self.joined(before.text, text))
            done = before
        }
        let rest = try await recognition(of: Array(audio[before.count...])).text
        return Self.joined(before.text, rest)
    }

    /// It tells languages apart by itself, so it needs no clip.
    func recognition(of audio: [Float], after clip: [Float]?) async throws -> Recognition {
        try await recognition(of: audio)
    }

    private func recognition(of audio: [Float]) async throws -> Recognition {
        let padded = audio + [Float](repeating: 0, count: max(0, Self.shortest - audio.count))
        let wave = QwenQuestion.wave(padded).base64EncodedString()
        let guess = try await reply(to: wave, padded.count, in: nil)
        // No language: nobody spoke.
        guard let language = guess.language else { return Recognition(text: "", confidence: guess.confidence) }
        // A guest may speak another language, but a few words are not enough to tell.
        let isPossible = languages.contains(language) || audio.count >= Self.enoughForAnyLanguage
        if guess.languageConfidence >= sureOfLanguage, isPossible { return guess.recognition }
        var best: QwenReply?
        for language in languages {
            let reply = try await reply(to: wave, padded.count, in: language)
            if best.map({ reply.confidence > $0.confidence }) ?? true { best = reply }
        }
        return (best ?? guess).recognition
    }

    private func reply(to wave: String, _ count: Int, in language: String?) async throws -> QwenReply {
        let question = QwenQuestion(wave: wave, samples: count, language: language)
        return try JSONDecoder().decode(QwenReply.self, from: try await ask(question))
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
}

struct QwenQuestion: Encodable, Sendable {
    struct Prompt: Encodable, Sendable {
        let text: String
        let media: [String]

        enum CodingKeys: String, CodingKey {
            case text = "prompt_string"
            case media = "multimodal_data"
        }
    }

    let prompt: Prompt
    /// Always the likeliest word.
    let temperature = 0
    let length: Int
    let probabilities = 1

    enum CodingKeys: String, CodingKey {
        case prompt, temperature
        case length = "n_predict"
        case probabilities = "n_probs"
    }

    /// With a language it only writes the words.
    init(wave: String, samples: Int, language: String?) {
        prompt = Prompt(
            text: "<|im_start|>system\n<|im_end|>\n<|im_start|>user\n"
                + LocalServer.mediaMarker + "<|im_end|>\n<|im_start|>assistant\n"
                + (language.map { "language \($0)<asr_text>" } ?? ""),
            media: [wave])
        // Nobody says more than about six tokens a second. A model that repeats itself would go on for ever.
        length = 24 + samples * 8 / HearingRules.sampleRate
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

struct QwenReply: Decodable {
    struct Token: Decodable { let logprob: Double }

    let content: String
    let tokens: [Token]?

    enum CodingKeys: String, CodingKey {
        case content
        case tokens = "completion_probabilities"
    }

    /// "language German<asr_text>Neuer Tab". The language is None if nobody spoke, and missing if it was given.
    private var parts: [Substring] {
        content.split(separator: "<asr_text>", maxSplits: 1, omittingEmptySubsequences: false)
    }

    var language: String? {
        guard parts.count == 2 else { return nil }
        let name = parts[0].replacing("language", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name == "None" || name.isEmpty ? nil : name
    }

    /// Of the token after "language".
    var languageConfidence: Float { tokens.flatMap { $0.count > 1 ? Float(exp($0[1].logprob)) : nil } ?? 0 }

    /// How sure it is of its words. One word that does not fit counts more than with a plain average.
    var confidence: Float {
        let all = (tokens ?? []).map(\.logprob)
        return all.isEmpty ? 0 : Float(exp(all.reduce(0, +) / Double(all.count)))
    }

    var recognition: Recognition {
        Recognition(text: (parts.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines), confidence: confidence)
    }
}

enum QwenLanguage {
    /// Those it knows, by the names it uses.
    private static let known: Set<String> = [
        "Chinese", "English", "Cantonese", "Arabic", "German", "French", "Spanish", "Portuguese", "Indonesian",
        "Italian", "Korean", "Russian", "Thai", "Vietnamese", "Japanese", "Turkish", "Hindi", "Malay", "Dutch",
        "Swedish", "Danish", "Finnish", "Polish", "Czech", "Filipino", "Persian", "Greek", "Hungarian", "Macedonian",
        "Romanian",
    ]

    /// The first languages set on the Mac, and always the two of Gallium. Each one more costs time when it is unsure.
    static func ofUser(_ preferred: [String] = Locale.preferredLanguages) -> [String] {
        let english = Locale(identifier: "en")
        let own = preferred.compactMap { Locale.Language(identifier: $0).languageCode?.identifier }
            .compactMap(english.localizedString(forLanguageCode:)).filter(known.contains)
        return (own.prefix(2) + ["German", "English"]).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
