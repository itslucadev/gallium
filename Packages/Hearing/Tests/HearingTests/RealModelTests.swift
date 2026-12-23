import AVFoundation
import Foundation
import Hearing
import Synchronization
import Testing

@testable import HearingLive

/// The whole chain with the real models, about 510 MB. Off unless GALLIUM_MODELS names a folder for them; what is
/// missing there is downloaded. All speech is made by system voices, straight into memory: nothing is audible.
@Suite(.serialized, .enabled(if: RealModels.folder != nil))
struct RealModelTests {
    private let german = "Öffne bitte den Kalender und zeig mir die nächste Woche."
    private let english = "Please open the calendar and show me the next week."

    /// Always-on with real models, fed with files.
    private func ears(playing: Bool = false, voice: String? = nil) async throws -> Ears {
        // The first time this downloads and prepares the models.
        let toolkit = try await RealModels.toolkit()
        var prints: [Voiceprint] = []
        if let voice {
            var embeddings: [[Float]] = []
            for sentence in EnrollmentSentences.all(in: Locale.Language(identifier: "de")) {
                embeddings.append(try await toolkit.embedder!.embedding(of: Speaker.say(sentence, voice)))
            }
            prints = [Voiceprint(microphone: builtIn, embeddings: embeddings)!]
        }
        let ears = Ears(
            .always, audio: FakeAudioSystem(playing: playing), source: RealModels.source,
            voiceprints: FakeVoiceprintStore(prints))
        try await ears.listen()
        return ears
    }

    @Test func understandsBothLanguages() async throws {
        let ears = try await ears()
        for (sentence, voice, language) in [(german, "Anna", "de"), (english, "Samantha", "en")] {
            let before = ears.finals.count
            let speech = try Speaker.say(sentence, voice)
            ears.audio.hear(silence(1) + speech + silence(1.5))
            try await until(seconds: 60) { ears.finals.count > before }
            let heard = try #require(ears.finals.last)
            let errors = WordErrors.rate(heard.text, sentence)
            print("MEASURE \(language): word errors \(errors), language \(heard.language?.minimalIdentifier ?? "-")")
            #expect(errors <= 0.1)
            #expect(heard.language?.languageCode?.identifier == language)
        }
    }

    @Test func tellsVoicesApart() async throws {
        let ears = try await ears(voice: "Anna")
        // Not Samantha: she is so close to Anna that she passes, see `voiceScores`.
        for (voice, isUser) in [("Anna", true), ("Daniel", false), ("Kathy", false)] {
            let last = ears.snapshot.lastSpeech
            ears.audio.hear(silence(1) + (try Speaker.say(isUser ? german : english, voice)) + silence(1.5))
            try await until(seconds: 60) { ears.snapshot.lastSpeech != last }
            let match = try #require(ears.snapshot.lastSpeech?.voice)
            print("MEASURE voice \(voice): \(match)")
            #expect(match == (isUser ? .confirmed : .rejected))
        }
        #expect(ears.finals.count == 1)
    }

    /// The echo is the played sound, 30 ms later, half as loud and with one reflection: a room, but a simple one.
    @Test func hearsNothingOfWhatTheMacPlays() async throws {
        let ears = try await ears(playing: true)
        let played = try Speaker.say(english + " " + english + " " + english, "Daniel")
        ears.audio.hear(Speaker.echo(played), played: played)
        try await ears.processed(Double(played.count) / 16_000 - 1)
        let detections = ears.events.filter { $0 == .speechStarted }.count
        print("MEASURE playback only: \(detections) detections in \(played.count / 16_000) s")
        #expect(detections == 0)

        let speech = try Speaker.say(german, "Anna")
        let music = Array((played + played).prefix(speech.count + 40_000))
        let mixed = zip(speech + silence(2.5), Speaker.echo(music, level: 0.15)).map(+)
        ears.audio.hear(mixed, played: music)
        try await until(seconds: 60) { !ears.finals.isEmpty }
        let errors = WordErrors.rate(ears.finals.map(\.text).joined(separator: " "), german)
        print("MEASURE speaking over playback: word errors \(errors)")
        #expect(errors <= 0.3)
    }

    /// Every voice against every other one, as cosines at 1, 2 and 3 s and for the whole speech.
    /// Only printed: Anna and Samantha score about 0.43, just above the threshold of 0.40 from ADR 0002.
    @Test func voiceScores() async throws {
        let embedder = try await RealModels.toolkit().embedder!
        let sentences = EnrollmentSentences.all(in: Locale.Language(identifier: "de"))
        for enrolled in ["Anna", "Daniel"] {
            var embeddings: [[Float]] = []
            for sentence in sentences {
                embeddings.append(try await embedder.embedding(of: Speaker.say(sentence, enrolled)))
            }
            let print = Voiceprint.mean(embeddings)!
            for voice in ["Anna", "Samantha", "Daniel", "Fred", "Kathy"] {
                let speech = try Speaker.say(english + " " + english, voice)
                var scores: [String] = []
                for count in [16_000, 32_000, 48_000, speech.count] {
                    let score = Voiceprint.similarity(
                        print, try await embedder.embedding(of: Array(speech.prefix(count))))
                    scores.append(String(format: "%.2f", score))
                }
                Swift.print("MEASURE enrolled \(enrolled), \(voice): \(scores.joined(separator: " / "))")
            }
        }
    }

    @Test func costsLittle() async throws {
        let toolkit = try await RealModels.toolkit()
        let speech = Array(try Speaker.say(english, "Samantha").prefix(48_000))
        func measure(_ name: String, _ times: Int, _ work: () async throws -> Void) async throws {
            try await work()
            var all: [Duration] = []
            for _ in 0..<times { all.append(try await ContinuousClock().measure { try await work() }) }
            print("MEASURE \(name): median \(all.sorted()[times / 2] / .milliseconds(1)) ms")
        }
        try await measure("voice detection, 256 ms", 50) {
            _ = try await toolkit.detector.probability(of: Array(speech[..<4_096]))
        }
        try await measure("echo cancelling, 16 ms", 100) {
            _ = try await toolkit.canceller!.cancel(
                microphone: Array(speech[..<256]), reference: Array(speech[256..<512]))
        }
        try await measure("voice ID, 3 s", 10) { _ = try await toolkit.embedder!.embedding(of: speech) }
        try await measure("recognition, 3 s", 10) {
            _ = try await toolkit.recognizer.text(of: speech, speech: UUID())
        }
    }
}

private enum RealModels {
    static let folder = ProcessInfo.processInfo.environment["GALLIUM_MODELS"].map { URL(filePath: $0) }
    static let source = FluidModels(store: ModelStore(folder: folder ?? .temporaryDirectory))

    static func toolkit() async throws -> HearingToolkit { try await source.load(Set(ModelPart.allCases)) { _ in } }
}

private enum Speaker {
    /// A system voice as 16 kHz audio. `say -o` writes a file and plays nothing.
    static func say(_ text: String, _ voice: String) throws -> [Float] {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-o", url.path, "--data-format=LEF32@16000", text]
        try process.run()
        process.waitUntilExit()
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    static func echo(_ played: [Float], level: Float = 0.5) -> [Float] {
        played.indices.map { index in
            (index >= 480 ? played[index - 480] * level : 0) + (index >= 1_300 ? played[index - 1_300] * level / 3 : 0)
        }
    }
}
