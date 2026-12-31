import Foundation
import Hearing

@testable import HearingLive

/// A program that reads audio and writes text, to measure a model before Gallium has a runtime for it. For every speech
/// it gets the number of samples (32 bits) and the samples (32-bit floats, 16 kHz), and answers with one line:
/// language, how sure it is and the text, with tabs between them.
actor ProgramRecognizer: SpeechRecognizer {
    private let input = Pipe()
    private let output = Pipe()
    private let process = Process()

    init(_ command: [String]) throws {
        process.executableURL = URL(filePath: command[0])
        process.arguments = Array(command.dropFirst())
        process.standardInput = input
        process.standardOutput = output
        try process.run()
    }

    func text(of audio: [Float], speech: UUID) throws -> String { try recognition(of: audio, after: nil).text }

    func recognition(of audio: [Float], after clip: [Float]?) throws -> Recognition {
        var data = withUnsafeBytes(of: UInt32(audio.count).littleEndian) { Data($0) }
        audio.withUnsafeBytes { data.append(contentsOf: $0) }
        try input.fileHandleForWriting.write(contentsOf: data)
        var line = Data()
        while let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte[0] != 10 {
            line.append(byte)
        }
        let parts = String(decoding: line, as: UTF8.self).split(separator: "\t", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw CocoaError(.fileReadCorruptFile) }
        return Recognition(text: String(parts[2]), confidence: Float(parts[1]) ?? 0)
    }
}
