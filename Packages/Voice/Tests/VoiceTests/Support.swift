import AVFAudio
import Core
import Foundation
import Network
import Synchronization
import Testing
import Voice

@testable import VoiceLive

/// Renders at the pace of a real speaker, but into memory. Nothing is audible.
final class OfflineOutput: AudioOutput {
    static let sampleRate = 48_000.0
    private struct State {
        var recording: [Float] = []
        var isRunning = false
    }
    private let state = Mutex(State())

    var recording: [Float] { state.withLock { $0.recording } }
    var seconds: Double { Double(recording.count) / Self.sampleRate }

    func start(_ source: @escaping SoundSource) async throws {
        state.withLock { $0.isRunning = true }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2))
        nonisolated(unsafe) let graph = try SpeechGraph(offline: format, source: source)
        try graph.engine.start()
        let (ready, continuation) = AsyncStream<Void>.makeStream()
        let thread = Thread { [self] in
            let block: AVAudioFrameCount = 480
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: block) else { return }
            continuation.finish()
            var next = ContinuousClock.now
            while state.withLock({ $0.isRunning }) {
                next += .milliseconds(10)
                let wait = next - ContinuousClock.now
                if wait > .zero { Thread.sleep(forTimeInterval: wait / .seconds(1)) }
                // After a stall a speaker goes on, it does not play the missed time all at once.
                if wait < .milliseconds(-50) { next = .now }
                guard (try? graph.engine.renderOffline(block, to: buffer)) == .success,
                    let left = buffer.floatChannelData?[0]
                else { continue }
                let samples = Array(UnsafeBufferPointer(start: left, count: Int(buffer.frameLength)))
                state.withLock { $0.recording += samples }
            }
            graph.engine.stop()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        for await _ in ready {}
    }

    func stop() async { state.withLock { $0.isRunning = false } }
}

struct BrokenOutput: AudioOutput {
    func start(_ source: @escaping SoundSource) async throws { throw CocoaError(.featureUnsupported) }
    func stop() async {}
}

/// Stretches of sound and silence in a recording, in milliseconds.
struct Loudness {
    /// Silent stretches of at least 2 ms between the first and the last sound.
    private(set) var gaps: [Double] = []
    /// From the first to the last sound.
    private(set) var length = 0.0
    /// The same without the gaps.
    var sound: Double { length - gaps.reduce(0, +) }

    init(_ samples: [Float], sampleRate: Double = OfflineOutput.sampleRate) {
        let loud = samples.indices.filter { abs(samples[$0]) > 0.02 }
        guard let first = loud.first, let last = loud.last else { return }
        let scale = 1_000 / sampleRate
        length = Double(last - first) * scale
        gaps = zip(loud, loud.dropFirst()).map { Double($1 - $0) * scale }.filter { $0 >= 2 }
    }
}

/// Speaks the protocol of ElevenLabs on this Mac: every character is a piece of a tone.
final class ScriptedServer: Sendable {
    enum Fault: Sendable {
        /// Hangs up.
        case drop
        /// Reports an error, then hangs up.
        case error(String)
        /// Says nothing any more.
        case silence
    }

    struct Script: Sendable {
        /// After this many characters of sound.
        var fault: (after: Int, Fault)?
        var delay = Duration.milliseconds(5)
        var hasAlignment = true
        /// Longer ones give a busy Mac more time to send the next.
        var millisecondsPerCharacter = 10
        /// Hangs up as soon as this many sentences are complete.
        var dropsAfterSentences: Int?
    }

    private struct State {
        var connections: [NWConnection] = []
        var texts: [[String]] = []
    }

    private let listener: NWListener
    private let state = Mutex(State())
    private let scripts: @Sendable (Int) -> Script

    /// `scripts` gets the number of the connection, from 0.
    init(_ scripts: @escaping @Sendable (Int) -> Script = { _ in Script() }) async throws {
        self.scripts = scripts
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let options = NWProtocolWebSocket.Options()
        let collected = KeyBox()
        options.setClientRequestHandler(.global()) { _, headers in
            collected.add(headers.first { $0.name.lowercased() == "xi-api-key" }?.value ?? "")
            return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        self.collected = collected
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        listener = try NWListener(using: parameters)
        let (ready, continuation) = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { continuation.finish() } }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: .global())
        for await _ in ready {}
    }

    deinit { listener.cancel() }

    private let collected: KeyBox

    final class KeyBox: Sendable {
        private let keys = Mutex<[String]>([])
        func add(_ key: String) { keys.withLock { $0.append(key) } }
        var all: [String] { keys.withLock { $0 } }
    }

    var base: URL {
        URL(string: "ws://127.0.0.1:\(listener.port?.rawValue ?? 0)/v1/") ?? URL(filePath: "/")
    }
    /// What each connection was asked to say.
    var texts: [[String]] { state.withLock { $0.texts } }
    var keys: [String] { collected.all }

    private func accept(_ connection: NWConnection) {
        let number = state.withLock { state in
            state.connections.append(connection)
            state.texts.append([])
            return state.connections.count - 1
        }
        connection.start(queue: .global())
        let (messages, continuation) = AsyncStream<[String: Any]>.makeStream()
        receive(connection, continuation)
        nonisolated(unsafe) let incoming = messages
        Task { await self.serve(connection, number: number, incoming, script: self.scripts(number)) }
    }

    private func receive(_ connection: NWConnection, _ messages: AsyncStream<[String: Any]>.Continuation) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard error == nil, let data, !data.isEmpty,
                let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return messages.finish() }
            nonisolated(unsafe) let sendable = message
            messages.yield(sendable)
            self?.receive(connection, messages)
        }
    }

    private func serve(
        _ connection: NWConnection, number: Int, _ messages: sending AsyncStream<[String: Any]>, script: Script
    ) async {
        var spoken = 0
        var phase = 0
        var sentences = 0
        /// True if the connection is over.
        func fault() async -> Bool {
            guard let (after, fault) = script.fault, spoken >= after else { return false }
            switch fault {
            case .drop: connection.cancel()
            case .error(let code):
                await send(["message": "scripted", "error": code, "code": 1008], on: connection)
                connection.cancel()
            case .silence: break
            }
            return true
        }
        if await fault() { return }
        for await message in messages {
            for input in message["inputs"] as? [[String: Any]] ?? [] {
                guard let text = input["text"] as? String else { continue }
                state.withLock { $0.texts[number].append(text) }
                var rest = Array(text)
                while !rest.isEmpty {
                    let limit = script.fault.map { max(0, $0.after - spoken) } ?? .max
                    let chunk = rest.prefix(min(8, limit))
                    rest.removeFirst(chunk.count)
                    spoken += chunk.count
                    if !chunk.isEmpty {
                        var reply: [String: Any] = [
                            "audio": tone(chunk.count * script.millisecondsPerCharacter * 24, phase: &phase)
                        ]
                        if script.hasAlignment {
                            reply["alignment"] = [
                                "chars": chunk.map(String.init),
                                "char_start_times_ms": chunk.indices.map { offset in
                                    (offset - chunk.startIndex) * script.millisecondsPerCharacter
                                }, "char_durations_ms": chunk.map { _ in script.millisecondsPerCharacter },
                            ]
                        }
                        try? await Task.sleep(for: script.delay)
                        await send(reply, on: connection)
                    }
                    if await fault() { return }
                }
                await send(["is_final_audio_for_turn": true], on: connection)
                sentences += 1
                if sentences == script.dropsAfterSentences { return connection.cancel() }
            }
            if message["close_socket"] as? Bool == true {
                await send(["is_final": true], on: connection)
                return connection.cancel()
            }
        }
    }

    private func tone(_ count: Int, phase: inout Int) -> String {
        var data = Data(capacity: count * 2)
        for _ in 0..<count {
            // 600 Hz: 40 samples per wave.
            let value = Int16(12_000 * sin(Double(phase % 40) / 40 * 2 * .pi))
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
            phase += 1
        }
        return data.base64EncodedString()
    }

    private func send(_ message: [String: Any], on connection: NWConnection) async {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        let context = NWConnection.ContentContext(
            identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        await withCheckedContinuation { done in
            connection.send(
                content: data, contentContext: context, isComplete: true,
                completion: .contentProcessed { _ in done.resume() })
        }
    }
}

/// Answers HTTP requests and keeps them.
final class StubTransport: Transport {
    private let sent = Mutex<[URLRequest]>([])
    private let answer: @Sendable (URLRequest) throws -> (body: Data, status: Int)

    init(_ answer: @escaping @Sendable (URLRequest) throws -> (body: Data, status: Int) = { _ in (Data(), 404) }) {
        self.answer = answer
    }

    var requests: [URLRequest] { sent.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        sent.withLock { $0.append(request) }
        return try answer(request)
    }
}

/// A voice with everything around it replaced.
final class Bench: Sendable {
    private final class Notes: Sendable {
        let problems = Mutex<[Problem]>([])
        let systemTexts = Mutex<[String]>([])
        let key: Mutex<String?>
        let isKeyLocked = Mutex(false)
        init(key: String?) { self.key = Mutex(key) }

        func readKey() throws -> String? {
            if isKeyLocked.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return key.withLock { $0 }
        }
    }

    let output = OfflineOutput()
    let voice: LiveVoice
    private let notes: Notes

    var problems: [Problem] { notes.problems.withLock { $0 } }
    /// What the system voice was asked to say.
    var systemTexts: [String] { notes.systemTexts.withLock { $0 } }

    func use(key: String?) { notes.key.withLock { $0 = key } }
    /// Reading the key fails from now on.
    func lockKey() { notes.isKeyLocked.withLock { $0 = true } }

    /// The system voice is a tone as well, 10 ms for each character, unless it is the real one.
    init(
        server: URL, key: String? = "test-key", choice: VoiceChoice = .preselected, output: (any AudioOutput)? = nil,
        limits: ElevenLabsSpeech.Limits = .init(), transport: StubTransport = StubTransport(),
        usesRealSystemVoice: Bool = false,
        pauses: (short: Duration, long: Duration) = (.seconds(30), .seconds(600))
    ) {
        let notes = Notes(key: key)
        self.notes = notes
        var system = SystemSpeech()
        if !usesRealSystemVoice {
            system.renderer = {
                { text, _ in
                    notes.systemTexts.withLock { $0.append(text) }
                    let count = text.count * 240
                    let (stream, continuation) = AsyncStream<[Float]>.makeStream()
                    continuation.yield((0..<count).map { 0.35 * sin(Float($0 % 40) / 40 * 2 * .pi) })
                    continuation.finish()
                    return stream
                }
            }
        }
        voice = LiveVoice(
            key: notes.readKey, choice: { choice },
            report: { problem in notes.problems.withLock { $0.append(problem) } }, output: output ?? self.output,
            elevenLabs: ElevenLabsSpeech(base: server, limits: limits), transport: transport, system: system,
            pauses: pauses)
    }

    /// Speaks text that is already complete and returns all events.
    func say(_ pieces: String..., language: Locale.Language? = nil) async throws -> [SpeechEvent] {
        let (text, writer) = AsyncStream<String>.makeStream()
        for piece in pieces { writer.yield(piece) }
        writer.finish()
        var events: [SpeechEvent] = []
        for try await event in voice.speak(text, language: language) { events.append(event) }
        return events
    }
}

let nowhere = URL(string: "ws://127.0.0.1:9/v1/")!

/// Waits until something is true, at most two seconds.
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
