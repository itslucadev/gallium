import AVFoundation
import CryptoKit
import Foundation

enum Audio {
    /// A system voice, straight into memory. `say -o` plays nothing.
    /// Kept in the temporary folder, so that all recognizers hear the same and nobody waits for the voices twice.
    static func say(_ text: String, _ voice: String) throws -> [Float] {
        let folder = URL.temporaryDirectory.appending(path: "gallium-recognizer-check")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = SHA256.hash(data: Data((voice + text).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let done = folder.appending(path: name + ".wav")
        if FileManager.default.fileExists(atPath: done.path) { return try read(done) }
        let url = folder.appending(path: UUID().uuidString + ".wav")
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-o", url.path, "--data-format=LEF32@16000", text]
        try process.run()
        process.waitUntilExit()
        try FileManager.default.moveItem(at: url, to: done)
        return try read(done)
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: .init(file.length)),
            let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: whole)
        guard file.processingFormat != format else { return samples(whole) }
        let ratio = 16_000 / file.processingFormat.sampleRate
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
            let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: .init(Double(file.length) * ratio) + 1_024)
        else { throw CocoaError(.fileReadCorruptFile) }
        var isGiven = false
        converter.convert(to: result, error: nil) { _, status in
            status.pointee = isGiven ? .endOfStream : .haveData
            defer { isGiven = true }
            return isGiven ? nil : whole
        }
        return samples(result)
    }

    private static func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    static func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * 16_000)) }

    /// The same for every run.
    struct Noise: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Noise with more weight on low tones, as in a room with a fan.
    static func fan(_ count: Int, level: Float, seed: UInt64) -> [Float] {
        var (random, low) = (Noise(state: seed), Float(0))
        let raw = (0..<count).map { _ -> Float in
            low = 0.95 * low + 0.05 * Float.random(in: -1...1, using: &random)
            return low
        }
        let scale = level / max(rms(raw), .leastNormalMagnitude)
        return raw.map { $0 * scale }
    }

    /// Short knocks, as from a keyboard.
    static func typing(_ count: Int, seed: UInt64) -> [Float] {
        var random = Noise(state: seed)
        var result = fan(count, level: 0.001, seed: seed)
        var at = 0
        while at < count {
            for index in at..<min(at + 400, count) {
                result[index] += Float.random(in: -0.2...0.2, using: &random) * exp(-Float(index - at) / 60)
            }
            at += Int.random(in: 1_500...4_500, using: &random)
        }
        return result
    }

    static func hum(_ count: Int) -> [Float] {
        (0..<count).map {
            0.05 * sin(Float($0) * 2 * .pi * 100 / 16_000) + 0.02 * sin(Float($0) * 2 * .pi * 300 / 16_000)
        }
    }

    /// A few notes one after the other.
    static func melody(_ count: Int) -> [Float] {
        let notes: [Float] = [262, 330, 392, 523, 392, 330]
        return (0..<count).map { index in
            let place = index % 5_000
            return 0.15 * sin(Float(index) * 2 * .pi * notes[index / 5_000 % notes.count] / 16_000)
                * exp(-Float(place) / 2_500)
        }
    }

    static func rms(_ audio: [Float]) -> Float {
        (audio.reduce(0) { $0 + $1 * $1 } / Float(max(audio.count, 1))).squareRoot()
    }

    static func mixed(_ speech: [Float], decibels: Float, seed: UInt64) -> [Float] {
        let loud = speech.filter { abs($0) > 0.01 }
        let noise = fan(speech.count, level: rms(loud) * pow(10, -decibels / 20), seed: seed)
        return zip(speech, noise).map(+)
    }
}
