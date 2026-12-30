import AVFAudio
import Core
import Foundation
import Testing
import Voice

@testable import VoiceLive

/// Speaks through the real ElevenLabs into memory, with invented content only. Needs the network and a key, so it runs
/// only when asked for: `GALLIUM_LIVE_VOICE=1 swift test --package-path Packages/Voice --filter LiveTests`.
/// Costs about 300 credits. With `GALLIUM_VOICE_RECORDINGS=<folder>` it keeps what was spoken as WAV files.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GALLIUM_LIVE_VOICE"] == "1"), .serialized)
struct LiveTests {
    /// The development key, read by the tool that stored it, so that macOS shows no prompt.
    private static func developmentKey() throws -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-a", "gallium-dev", "-s", "gallium-elevenlabs", "-w"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0
            ? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    private static let service = URL(string: "wss://api.elevenlabs.io/v1/")!

    @Test(arguments: [
        ("de", "Der Zug fährt um 15:30 Uhr ab. Am 3. Mai kostet er 12,50 €. Soll ich ihn buchen?", 3),
        ("en", "Your meeting is at 3:30 p.m. today. Dr. Miller cannot come. Shall I move it?", 3),
    ])
    func speaksAStreamedAnswer(language: String, answer: String, sentences: Int) async throws {
        let key = try #require(try Self.developmentKey())
        let bench = Bench(server: Self.service, key: key)
        let reference = bench.voice.playedAudio()
        let (text, writer) = AsyncStream<String>.makeStream()
        let start = ContinuousClock.now
        let events = bench.voice.speak(text, language: Locale.Language(identifier: language))
        // About as fast as a small model writes.
        let writing = Task {
            for word in answer.split(separator: " ", omittingEmptySubsequences: false) {
                writer.yield(word + " ")
                try? await Task.sleep(for: .milliseconds(40))
            }
            writer.finish()
            return ContinuousClock.now - start
        }
        var started: Duration?
        var spoken: [String] = []
        for try await event in events {
            switch event {
            case .started: started = ContinuousClock.now - start
            case .spoke(let sentence): spoken.append(sentence)
            }
        }
        let written = await writing.value
        #expect(spoken.count == sentences)
        #expect(spoken.joined(separator: " ") == answer)
        #expect(bench.problems.isEmpty && bench.systemTexts.isEmpty)
        #expect(try #require(started) < written)

        // Every piece has to follow the one before: a hole here is one the voice did not make itself.
        var holes: [Double] = []
        var end: Double?
        let reader = Task {
            var pieces: [PlayedAudio] = []
            for await piece in reference { pieces.append(piece) }
            return pieces
        }
        try await Task.sleep(for: .milliseconds(50))
        reader.cancel()
        for piece in await reader.value {
            let time = AVAudioTime.seconds(forHostTime: piece.hostTime)
            if let end, time - end > 0.02 { holes.append((time - end) * 1_000) }
            end = time + Double(piece.samples.count) / piece.sampleRate
        }
        #expect(holes == [])
        let pauses = Loudness(bench.output.recording).gaps.filter { $0 > 100 }.map { Int($0) }
        print(
            "live: \(language) first sound \(Int((started ?? .zero) / .milliseconds(1))) ms after the request,",
            "text complete after \(Int(written / .milliseconds(1))) ms, holes \(holes), pauses in the voice \(pauses) ms,",
            "\(answer.count) characters")
        try keep(bench.output.recording, as: "answer-\(language)")
    }

    @Test func aWrongKeyFallsBack() async throws {
        let bench = Bench(server: Self.service, key: "sk_wrong")
        #expect(try await bench.say("Still here.") == [.started, .spoke("Still here.")])
        #expect(bench.problems == [.invalidKey(service: "ElevenLabs")])
    }

    @Test func listsAndPreviewsTheVoicesOfTheAccount() async throws {
        let key = try #require(try Self.developmentKey())
        let output = OfflineOutput()
        let voice = LiveVoice(
            key: { key }, choice: { .preselected }, report: { _ in }, output: output, elevenLabs: ElevenLabsSpeech(),
            transport: HTTPTransport())
        let voices = try await voice.voices(from: .elevenLabs)
        let river = try #require(voices.first { $0.id == .preselected })
        print("live: \(voices.count) voices, samples of River in \(river.samples.keys.sorted())")
        for language in ["en", "de"] {
            let before = output.recording.count
            for try await _ in voice.preview(river, in: Locale.Language(identifier: language)) {}
            let sound = Loudness(Array(output.recording.dropFirst(before)))
            #expect(sound.length > 1_000)
            print("live: preview \(language) lasts \(Int(sound.length)) ms")
        }
    }

    private func keep(_ samples: [Float], as name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["GALLIUM_VOICE_RECORDINGS"] else { return }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: OfflineOutput.sampleRate, channels: 1))
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        for (index, sample) in samples.enumerated() { buffer.floatChannelData?[0][index] = sample }
        let file = try AVAudioFile(
            forWriting: URL(filePath: folder).appending(path: "\(name).wav"), settings: format.settings)
        try file.write(from: buffer)
    }
}
